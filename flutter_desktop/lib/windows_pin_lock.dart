// Windows POS opening PIN (owner requirement 2026-11-29): the everyday POS on
// the trusted restaurant PC asks for a 4-digit PIN once per start. It works
// offline, is separate from the 5-digit trusted-device PIN of phones/PWAs and
// is NOT a cloud password or a substitute for owner MFA.
//
// The PIN is never in the repository. On the first start the owner sets it on
// the PC (enter + confirm). Only a salted PBKDF2 verifier is stored in the
// local `auth_settings` table; wrong tries are counted persistently.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'local_accounts.dart';
import 'brand.dart';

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

/// Shows the PIN screen until the right PIN is entered, then [child].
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
  final pin = TextEditingController(), again = TextEditingController();
  String? message;
  bool busy = false;
  bool get creating => !widget.lock.isSet;

  Future<void> _submit() async {
    if (busy) return;
    setState(() { busy = true; message = null; });
    try {
      if (creating) {
        if (pin.text != again.text) {
          message = 'İki PIN aynı değil.';
        } else {
          await widget.lock.setInitial(pin.text);
          widget.onUnlocked();
          return;
        }
      } else {
        switch (await widget.lock.verify(pin.text)) {
          case PinResult.ok:
            widget.onUnlocked();
            return;
          case PinResult.wrong:
            message = 'PIN yanlış.';
          case PinResult.locked:
            message = 'Çok fazla hatalı deneme. ${widget.lock.lockedFor.inSeconds + 1} sn sonra tekrar deneyin.';
        }
      }
    } on FormatException catch (e) {
      message = e.message;
    }
    if (!mounted) return;
    pin.clear();
    again.clear();
    setState(() => busy = false);
  }

  Widget _field(TextEditingController c, String label, Key key, {bool submit = false}) => SizedBox(
        width: 260,
        child: TextField(
          key: key, controller: c, obscureText: true, autofocus: key == const ValueKey('pin-entry'),
          keyboardType: TextInputType.number, textAlign: TextAlign.center,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
          style: const TextStyle(fontSize: 26, letterSpacing: 10, fontWeight: FontWeight.w700),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
          onSubmitted: (_) { if (submit) _submit(); },
        ),
      );

  @override
  void dispose() {
    pin.dispose();
    again.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0xff0A2C21), Color(0xff174B39), Color(0xff27654E)]),
      ),
      child: Center(child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Container(
          width: 404,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 30),
          decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(26),
            boxShadow: const [BoxShadow(color: Color(0x40051B14), blurRadius: 36, offset: Offset(0,16))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.asset('assets/brand/nohut-logo.webp', width: 76, height: 76,
              semanticLabel: 'Nohut Falafel'),
            const SizedBox(height: 14),
            Text(creating ? 'PIN oluşturun' : 'Nohut POS',
              style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(creating ? 'Bu bilgisayar için 4 haneli bir PIN belirleyin.' : '4 haneli PIN’inizi girin.',
              textAlign: TextAlign.center, style: const TextStyle(color: NohutBrand.muted)),
            const SizedBox(height: 24),
            _field(pin, creating ? 'Yeni PIN' : 'PIN', const ValueKey('pin-entry'), submit: !creating),
            if (creating) ...[
              const SizedBox(height: 14),
              _field(again, 'PIN tekrar', const ValueKey('pin-confirm'), submit: true),
            ],
            if (message != null)
              Container(
                margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xffFFF0ED), borderRadius: BorderRadius.circular(10)),
                child: Semantics(liveRegion: true, child: Text(message!, key: const ValueKey('pin-message'),
                  textAlign: TextAlign.center, style: const TextStyle(color: Color(0xff982F24)))),
              ),
            const SizedBox(height: 18),
            SizedBox(width: 260, height: 48, child: FilledButton.icon(
              key: const ValueKey('pin-submit'), onPressed: busy ? null : _submit,
              icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.lock_open_outlined, size: 19),
              label: Text(creating ? 'PIN’i Kaydet' : 'Giriş Yap'),
            )),
          ]),
        ),
      )),
    ),
  );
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
            Text('PIN Değiştir', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text('Bu bilgisayarı açan 4 haneli PIN. Telefon ve web PIN’lerinden ayrıdır.'),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
              _f(cur, 'Mevcut PIN', 'pin-change-current'),
              _f(next, 'Yeni PIN', 'pin-change-new'),
              _f(conf, 'Yeni PIN tekrar', 'pin-change-confirm'),
              FilledButton(key: const ValueKey('pin-change-save'), onPressed: _save, child: const Text('Kaydet')),
            ]),
            if (message != null)
              Padding(padding: const EdgeInsets.only(top: 10),
                  child: Text(message!, key: const ValueKey('pin-change-message'),
                      style: TextStyle(color: ok ? const Color(0xff2E7D32) : const Color(0xffB3261E)))),
          ]),
        ),
      );
}
