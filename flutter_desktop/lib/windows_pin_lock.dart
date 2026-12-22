// Windows POS opening PIN (owner requirement 2026-11-29): the everyday POS on
// the trusted restaurant PC asks for a 4-digit PIN once per start. It works
// offline, is separate from the 5-digit trusted-device PIN of phones/PWAs and
// is NOT a cloud password or a substitute for owner MFA.
//
// The PIN is never in the repository. On the first start the owner sets it on
// the PC (enter + confirm). Only a salted PBKDF2 verifier is stored in the
// local `auth_settings` table; wrong tries are counted persistently.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'local_accounts.dart';
import 'brand.dart';
import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'pos_update.dart' show posBuild;
import 'notice.dart' show NoticeTone;

enum PinResult { ok, wrong, locked }

class WindowsPinLock {
  WindowsPinLock(this.auth, {DateTime Function()? clock, this.iterations = 120000})
      : _clock = clock ?? DateTime.now;
  final LocalAuth auth;
  final DateTime Function() _clock;
  final int iterations;
  static const _hashKey = 'win_pin_hash', _failedKey = 'win_pin_failed', _untilKey = 'win_pin_locked_until';

  String? _get(String k) {
    final r = auth.db.select('SELECT value FROM auth_settings WHERE key=?', [k]);
    return r.isEmpty ? null : r.single['value'] as String;
  }

  // Raw writes on purpose: LocalAuth.setSetting would copy the value into the audit log.
  void _put(String k, String v) => auth.db.execute(
      'INSERT INTO auth_settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value', [k, v]);

  bool get isSet => _get(_hashKey) != null;

  static bool validFormat(String pin) => RegExp(r'^\d{4}$').hasMatch(pin);

  /// Same digit four times is refused; anything else is the owner's choice.
  static bool weak(String pin) => pin.split('').toSet().length == 1;

  Duration get lockedFor {
    final until = DateTime.tryParse(_get(_untilKey) ?? '');
    if (until == null) return Duration.zero;
    final left = until.difference(_clock().toUtc());
    return left.isNegative ? Duration.zero : left;
  }

  Future<String> _hash(String pin) async {
    final rnd = Random.secure();
    final salt = Uint8List.fromList(List<int>.generate(16, (_) => rnd.nextInt(256)));
    final key = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256)
        .deriveKeyFromPassword(password: pin, nonce: salt);
    return 'pbkdf2-sha256\$$iterations\$${base64Encode(salt)}\$${base64Encode(await key.extractBytes())}';
  }

  Future<bool> _matches(String pin, String stored) async {
    final p = stored.split('\$');
    if (p.length != 4) return false;
    final key = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: int.parse(p[1]), bits: 256)
        .deriveKeyFromPassword(password: pin, nonce: base64Decode(p[2]));
    final got = await key.extractBytes(), want = base64Decode(p[3]);
    var diff = got.length ^ want.length;
    for (var i = 0; i < got.length && i < want.length; i++) {
      diff |= got[i] ^ want[i];
    }
    return diff == 0;
  }

  /// First start only: refuses once a PIN exists (changing needs the old one).
  Future<void> setInitial(String pin) async {
    if (isSet) throw StateError('pin_exists');
    if (!validFormat(pin) || weak(pin)) throw const FormatException('PIN 4 rakam olmalı ve aynı rakamlardan oluşmamalı.');
    _put(_hashKey, await _hash(pin));
    _put(_failedKey, '0');
    auth.db.execute('DELETE FROM auth_settings WHERE key=?', [_untilKey]);
    auth.db.execute('INSERT INTO auth_audit(at,actor,action,target,detail) VALUES(?,?,?,?,?)',
        [_clock().toUtc().toIso8601String(), null, 'windows_pin.set', 'windows', '{}']);
  }

  /// Five wrong tries lock for 1 minute, then each further wrong try doubles
  /// it (to at most 30 minutes). The counter survives restarts.
  Future<PinResult> verify(String pin) async {
    final stored = _get(_hashKey);
    if (stored == null) return PinResult.wrong;
    if (lockedFor > Duration.zero) return PinResult.locked;
    if (validFormat(pin) && await _matches(pin, stored)) {
      _put(_failedKey, '0');
      auth.db.execute('DELETE FROM auth_settings WHERE key=?', [_untilKey]);
      return PinResult.ok;
    }
    final failed = (int.tryParse(_get(_failedKey) ?? '') ?? 0) + 1;
    _put(_failedKey, '$failed');
    if (failed >= 5) {
      final minutes = min(30, 1 << min(5, failed - 5));
      _put(_untilKey, _clock().toUtc().add(Duration(minutes: minutes)).toIso8601String());
      auth.db.execute('INSERT INTO auth_audit(at,actor,action,target,detail) VALUES(?,?,?,?,?)',
          [_clock().toUtc().toIso8601String(), null, 'windows_pin.locked', 'windows', jsonEncode({'failed': failed})]);
      return PinResult.locked;
    }
    return PinResult.wrong;
  }

  /// Ayarlar › Güvenlik › PIN Değiştir: current PIN first, then the new one.
  Future<PinResult> change(String current, String next) async {
    final r = await verify(current);
    if (r != PinResult.ok) return r;
    if (!validFormat(next) || weak(next)) throw const FormatException('PIN 4 rakam olmalı ve aynı rakamlardan oluşmamalı.');
    _put(_hashKey, await _hash(next));
    auth.db.execute('INSERT INTO auth_audit(at,actor,action,target,detail) VALUES(?,?,?,?,?)',
        [_clock().toUtc().toIso8601String(), null, 'windows_pin.changed', 'windows', '{}']);
    return PinResult.ok;
  }
}

/// Number buttons instead of a text field, and no confirm button: the fourth
/// digit opens the POS (owner 2026-12-23). Shows the PIN screen until the right PIN is entered, then [child].
class WindowsPinGate extends StatefulWidget {
  const WindowsPinGate({super.key, required this.lock, required this.child});
  final WindowsPinLock lock;
  final Widget child;
  @override
  State<WindowsPinGate> createState() => _WindowsPinGateState();
}

class _WindowsPinGateState extends State<WindowsPinGate> {
  bool unlocked = false;
  @override
  Widget build(BuildContext context) => unlocked
      ? widget.child
      : _PinScreen(lock: widget.lock, onUnlocked: () => setState(() => unlocked = true));
}

class _PinScreen extends StatefulWidget {
  const _PinScreen({required this.lock, required this.onUnlocked});
  final WindowsPinLock lock;
  final VoidCallback onUnlocked;
  @override
  State<_PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<_PinScreen> {
  static const _length = 4;
  static const _months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
  static const _days = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];
  final _focus = FocusNode();
  late final Timer _tick;
  String pin = '';
  /// The new PIN from the first step, while it is asked a second time.
  String? first;
  String? message;
  bool busy = false;
  bool get creating => !widget.lock.isSet;
  Duration get _wait => widget.lock.lockedFor;
  bool get _locked => _wait > Duration.zero;

  @override
  void initState() {
    super.initState();
    // The clock, and the seconds left after too many wrong tries.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _digit(String d) {
    if (busy || _locked || pin.length >= _length) return;
    setState(() { pin += d; message = null; });
    if (pin.length == _length) unawaited(_submit());
  }

  void _delete() {
    if (busy || pin.isEmpty) return;
    setState(() => pin = pin.substring(0, pin.length - 1));
  }

  Future<void> _submit() async {
    final entered = pin;
    setState(() => busy = true);
    try {
      if (!creating) {
        switch (await widget.lock.verify(entered)) {
          case PinResult.ok:
            if (mounted) widget.onUnlocked();
            return;
          case PinResult.wrong:
            message = 'PIN yanlış. Yeniden deneyin.';
          case PinResult.locked:
            message = null;
        }
      } else if (first == null) {
        if (WindowsPinLock.weak(entered)) throw const FormatException('Aynı rakamlardan oluşan PIN seçilemez.');
        first = entered;
      } else if (first != entered) {
        first = null;
        message = 'İki PIN aynı değil. Baştan seçin.';
      } else {
        await widget.lock.setInitial(entered);
        if (mounted) widget.onUnlocked();
        return;
      }
    } on FormatException catch (e) {
      first = null;
      message = e.message;
    }
    if (mounted) setState(() { busy = false; pin = ''; });
  }

  /// The keyboard and its number block work like the buttons.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.backspace) {
      _delete();
      return KeyEventResult.handled;
    }
    final c = e.character ?? '';
    if (e is! KeyDownEvent || !RegExp(r'^[0-9]$').hasMatch(c)) return KeyEventResult.ignored;
    _digit(c);
    return KeyEventResult.handled;
  }

  static String _two(int n) => '$n'.padLeft(2, '0');

  /// Left: the brand, the time and the day, on plain Nohut green.
  Widget _brand(DateTime now, bool low) => ColoredBox(color: NohutBrand.green, child: ClipRect(child: Stack(children: [
    Positioned(right: -170, bottom: -170, child: Opacity(opacity: .07, child: Image.asset('assets/brand/nohut-logo.webp',
      width: 560, height: 560, color: NohutBrand.cream, excludeFromSemantics: true))),
    Positioned.fill(child: Padding(padding: EdgeInsets.all(low ? 32 : 52), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Container(width: 64, height: 64, padding: const EdgeInsets.all(3),
          decoration: const BoxDecoration(color: NohutBrand.cream, shape: BoxShape.circle),
          child: Image.asset('assets/brand/nohut-logo.webp', semanticLabel: 'Nohut Falafel')),
        const SizedBox(width: 16),
        const Expanded(child: Text('Nohut Falafel', style: TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 24, color: NohutBrand.cream))),
      ]),
      const Spacer(),
      Text('${_two(now.hour)}:${_two(now.minute)}', key: const ValueKey('pin-clock'), style: TextStyle(
        fontFamily: NohutBrand.headingFont, fontSize: low ? 84 : 124, height: 1, color: NohutBrand.cream)),
      const SizedBox(height: 18),
      const SizedBox(width: 120, child: LedgerDoubleRule(color: NohutBrand.gold)),
      const SizedBox(height: 18),
      Text('${now.day} ${_months[now.month - 1]} ${now.year}, ${_days[now.weekday - 1]}',
        style: const TextStyle(fontSize: 20, color: NohutBrand.cream)),
      const Spacer(),
      Text(posBuild > 0 ? 'NOHUT POS · SÜRÜM $posBuild' : 'NOHUT POS', style: Ledger.caps.copyWith(color: NohutBrand.gold)),
    ]))),
  ])));

  Widget _button(String key, double height, {String? digit, VoidCallback? onTap}) => Expanded(child: Padding(
    padding: const EdgeInsets.all(5),
    child: SizedBox(height: height, child: Material(
      color: digit == null ? Colors.transparent : NohutBrand.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NohutBrand.controlRadius),
        side: digit == null ? BorderSide.none : const BorderSide(color: Ledger.rule)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey(key), canRequestFocus: false, onTap: onTap,
        child: Center(child: digit != null
          ? Text(digit, style: TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 28, color: onTap == null ? NohutBrand.faint : NohutBrand.green))
          : Icon(Icons.backspace_outlined, size: 25, semanticLabel: 'Sil', color: onTap == null ? NohutBrand.faint : NohutBrand.green))),
    ))));

  Widget _pad(DateTime now, {required bool low, required bool logo}) {
    final locked = _locked, seconds = _wait.inSeconds + 1, open = !locked && !busy;
    final note = locked
        ? 'Çok fazla hatalı deneme. ${seconds >= 60 ? '${seconds ~/ 60} dk ${seconds % 60} sn' : '$seconds sn'} sonra deneyin.'
        : message;
    final greeting = switch (now.hour) { >= 5 && < 12 => 'Günaydın', >= 12 && < 18 => 'İyi günler', >= 18 && < 23 => 'İyi akşamlar', _ => 'İyi geceler' };
    final (title, text) = creating
        ? first == null ? ('PIN oluşturun', 'Bu bilgisayar için 4 rakam seçin.') : ('PIN’i tekrar girin', 'Aynı 4 rakamı bir kez daha girin.')
        : (greeting, 'Kasayı açmak için PIN’inizi girin.');
    Widget digit(String d) => _button('pin-$d', low ? 54 : 68, digit: d, onTap: open ? () => _digit(d) : null);
    return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: SizedBox(width: 340, child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        if (logo) ...[
          Image.asset('assets/brand/nohut-logo.webp', width: 76, height: 76, semanticLabel: 'Nohut Falafel'),
          const SizedBox(height: 14),
        ],
        Text(title, textAlign: TextAlign.center, style: Ledger.title(32)),
        const SizedBox(height: 6),
        Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, color: NohutBrand.muted)),
        SizedBox(height: low ? 18 : 28),
        Semantics(label: 'PIN: ${pin.length} / $_length hane', child: Row(key: const ValueKey('pin-dots'), mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < _length; i++) AnimatedContainer(duration: const Duration(milliseconds: 110),
            width: 18, height: 18, margin: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(shape: BoxShape.circle, color: i < pin.length ? NohutBrand.green : Colors.transparent,
              border: Border.all(width: 2, color: note != null ? NohutBrand.danger : i < pin.length ? NohutBrand.green : NohutBrand.faint))),
        ])),
        // Always the same height: the buttons never move under a finger.
        SizedBox(height: low ? 40 : 52, child: Center(child: busy
          ? const SizedBox(width: 120, child: LinearProgressIndicator(minHeight: 2))
          : note == null ? null : Semantics(liveRegion: true, child: Text(note, key: const ValueKey('pin-message'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w600, color: NohutBrand.danger))))),
        for (final row in const ['123', '456', '789']) Row(children: [for (final d in row.split('')) digit(d)]),
        Row(children: [
          const Expanded(child: SizedBox()),
          digit('0'),
          _button('pin-delete', low ? 54 : 68, onTap: open && pin.isNotEmpty ? _delete : null),
        ]),
        if (first != null) TextButton(key: const ValueKey('pin-restart'), onPressed: busy ? null : () => setState(() { first = null; pin = ''; }),
          child: const Text('Baştan seç')),
      ]))));
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Scaffold(backgroundColor: NohutBrand.cream, body: Focus(focusNode: _focus, autofocus: true, onKeyEvent: _key,
      child: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 860, low = box.maxHeight < 660;
        final pad = _pad(now, low: low, logo: !wide);
        return Listener(onPointerDown: (_) => _focus.requestFocus(), child: !wide ? pad : Row(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 5, child: _brand(now, low)),
            Expanded(flex: 6, child: pad),
          ]));
      })));
  }
}

/// Ayarlar › Güvenlik › PIN Değiştir.
class PinChangeCard extends StatefulWidget {
  const PinChangeCard({super.key, required this.lock});
  final WindowsPinLock lock;
  @override
  State<PinChangeCard> createState() => _PinChangeCardState();
}

class _PinChangeCardState extends State<PinChangeCard> {
  final cur = TextEditingController(), next = TextEditingController(), conf = TextEditingController();
  String? message;
  bool ok = false;

  Future<void> _save() async {
    try {
      if (next.text != conf.text) {
        setState(() { ok = false; message = 'Yeni PIN’ler aynı değil.'; });
        return;
      }
      final r = await widget.lock.change(cur.text, next.text);
      setState(() {
        ok = r == PinResult.ok;
        message = switch (r) {
          PinResult.ok => 'PIN değiştirildi. Eski PIN artık geçersiz.',
          PinResult.wrong => 'Mevcut PIN yanlış.',
          PinResult.locked => 'Çok fazla hatalı deneme. Biraz bekleyin.',
        };
      });
      if (r == PinResult.ok) { cur.clear(); next.clear(); conf.clear(); }
    } on FormatException catch (e) {
      setState(() { ok = false; message = e.message; });
    }
  }

  Widget _f(TextEditingController c, String l, String k) => SizedBox(
        width: 190,
        child: TextField(key: ValueKey(k), controller: c, obscureText: true, keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
            decoration: InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true)),
      );

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const NohutCardHead('PIN Değiştir', icon: Icons.lock_outline,
              subtitle: 'Bu bilgisayarı açan 4 haneli PIN. Telefon ve web PIN’lerinden ayrıdır.'),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
              _f(cur, 'Mevcut PIN', 'pin-change-current'),
              _f(next, 'Yeni PIN', 'pin-change-new'),
              _f(conf, 'Yeni PIN tekrar', 'pin-change-confirm'),
              FilledButton(key: const ValueKey('pin-change-save'), onPressed: _save, child: const Text('Kaydet')),
            ]),
            if (message != null)
              Padding(padding: const EdgeInsets.only(top: 10),
                  child: NohutNote(message!, textKey: const ValueKey('pin-change-message'),
                      tone: ok ? NoticeTone.success : NoticeTone.danger)),
          ]),
        ),
      );
}
