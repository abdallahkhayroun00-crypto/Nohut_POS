/// Hesabım in the cloud app, the same for Personel and Yönetici (owner
/// 2026-12-22): own details, name, username, PIN, face / fingerprint.
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'cloud_link.dart';
import 'pin_pad.dart';
import 'profile_pages.dart';
import 'style.dart';
import 'web_push.dart' show webPushIos;

class AccountCard extends StatefulWidget {
  const AccountCard({super.key, required this.link, required this.name, required this.onChanged});
  final CloudLink link;
  final String name;
  final VoidCallback onChanged;
  @override
  State<AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends State<AccountCard> {
  CloudLink get link => widget.link;
  bool? _supported;
  bool _quick = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final supported = await link.lock.supported(), on = await link.quickOn();
    if (mounted) setState(() { _supported = supported; _quick = on; });
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _sheet(String title, String help, List<_Field> fields, String button,
      Future<String?> Function(List<String> v) save) async {
    final done = await showModalBottomSheet<String>(context: context, isScrollControlled: true, showDragHandle: true,
        builder: (_) => _EditSheet(title: title, help: help, fields: fields, button: button, save: save));
    if (done == null || !mounted) return;
    _say(done);
    await _load();
    widget.onChanged();
  }

  Future<void> _name() => _sheet('İsmimi düzelt', 'Siparişlerde, vardiyada ve maaşta bu isim görünür.',
      [_Field('name', 'Ad Soyad', initial: widget.name, rule: (v) => v.trim().split(RegExp(r'\s+')).where((x) => x.length > 1).length < 2
          ? 'Adınızı ve soyadınızı yazın.' : null)],
      'Kaydet', (v) async {
        if (v[0] == widget.name) return 'İsim aynı.';
        final r = await link.enqueue('profile_name', {'name': v[0]});
        final (state, why) = await link.waitCommand('${r['requestId']}');
        if (state == 'rejected') throw FormatException(why ?? 'İsim kaydedilemedi.');
        // The name at the top of the app, also on the next opening.
        try { await link.loadCard(); } catch (_) {}
        return state == 'confirmed' ? 'İsminiz kaydedildi.' : 'Alındı. Nohut POS açılınca kaydedilir.';
      });

  String _after(String text, bool follows) =>
      follows ? text : '$text Yüz / parmak izini tekrar açın.';

  Future<void> _done(String? text) async {
    if (text == null || !mounted) return;
    _say(text);
    await _load();
    widget.onChanged();
  }

  /// iPhone gives a web app the face only through its own passkey window.
  static final bool _iphone = kIsWeb && webPushIos();
  static final String _lock = _iphone ? 'Face ID' : 'Yüz / parmak izi';

  /// The current PIN, already checked by the server.
  PinStep get _current => PinStep('Mevcut PIN’iniz', check: (v) => link.checkPin(v.last));

  Future<void> _username() async {
    String? name;
    await _sheet('Kullanıcı adını değiştir', 'Bundan sonra bu adla girersiniz. PIN’iniz aynı kalır.', [
      _Field('username', 'Yeni kullanıcı adı', initial: link.info?.username ?? '',
          rule: (v) => RegExp(r'^[a-zA-Z0-9._-]{3,32}$').hasMatch(v) ? null : 'En az 3 harf: harf, rakam, nokta, tire.'),
    ], 'Devam', (v) async {
      if (v[0].toLowerCase() == link.info?.username.toLowerCase()) throw const FormatException('Bu zaten sizin kullanıcı adınız.');
      name = v[0].toLowerCase();
      return null;
    });
    final next = name;
    if (next == null || !mounted) return;
    await _done(await choosePin(context, 'Kullanıcı adını onayla', const [PinStep('Mevcut PIN’iniz')],
        (v) async => _after('Kullanıcı adınız: $next.', await link.changeLogin(v[0], username: next))));
  }

  Future<void> _pin() async => _done(await choosePin(context, 'PIN değiştir', [
    _current,
    PinStep('Yeni PIN’inizi seçin', check: (v) async {
      if (v[0] == v[1]) throw const FormatException('Yeni PIN eskisiyle aynı.');
    }),
    PinStep('Yeni PIN’i tekrar seçin', check: (v) async {
      if (v[1] != v[2]) throw const FormatException('Yeni PIN’ler aynı değil.');
    }),
  ], (v) async => _after('PIN değişti. Diğer telefonlarınız yeni PIN’i bir kez ister.', await link.changeLogin(v[0], pin: v[1]))));

  Future<void> _face(bool on) async {
    if (!on) {
      await link.disableQuick();
      _say('Yüz / parmak izi kapatıldı.');
      return _load();
    }
    final pin = await choosePin(context, '$_lock ile aç', [_current], (v) async => v[0]);
    if (pin == null || !mounted) return;
    // A browser asks for the face only straight from a tap.
    if (kIsWeb) {
      final go = await showDialog<Future<bool>>(context: context, builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.fingerprint, size: 40),
        title: const Text('Son adım'),
        content: Text(_iphone
            ? 'iPhone “Geçiş anahtarı” (clé d’accès) penceresi açar: bu, Apple’ın Face ID kullanma yoludur. “Devam”a basın, '
              'telefona bakın. Bundan sonra uygulama Face ID ile açılır.'
            : 'Düğmeye basın ve telefonunuzun sorusunu onaylayın.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(key: const ValueKey('face-confirm'),
              onPressed: () => Navigator.pop(ctx, link.enableQuick(pin)), child: Text(_lock)),
        ]));
      if (go == null || !mounted) return;
      await _finish(go);
    } else {
      await _finish(link.enableQuick(pin));
    }
  }

  Future<void> _finish(Future<bool> asked) async {
    try {
      final ok = await asked;
      if (!mounted) return;
      ScaffoldMessenger.of(context).clearSnackBars();
      _say(ok ? 'Açıldı. Artık PIN yerine $_lock yeter.' : 'Açılmadı. $_lock onaylanmadı.');
    } catch (_) {
      if (mounted) _say('Bu telefon veya tarayıcı desteklemiyor. iPhone için iOS 18 ve ana ekrana ekli uygulama gerekir.');
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    const arrow = Icon(Icons.chevron_right);
    final supported = _supported ?? false;
    return Card(child: Column(children: [
      ListTile(key: const ValueKey('account-profile'), leading: const Icon(Icons.badge_outlined),
        title: const Text('Bilgilerim'), subtitle: const Text('Doğum günü, telefon, e-posta, IBAN, resim'), trailing: arrow,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ProfilePage(link: link, name: widget.name)))),
      const Divider(height: 1),
      if (link.info?.employeeId != null) ...[
        ListTile(key: const ValueKey('account-name'), leading: const Icon(Icons.edit_outlined),
          title: const Text('İsmimi düzelt'), subtitle: Text(widget.name), trailing: arrow, onTap: _name),
        const Divider(height: 1),
      ],
      ListTile(key: const ValueKey('account-username'), leading: const Icon(Icons.alternate_email),
        title: const Text('Kullanıcı adı'), subtitle: Text(link.info?.username ?? ''), trailing: arrow, onTap: _username),
      const Divider(height: 1),
      ListTile(key: const ValueKey('account-pin'), leading: const Icon(Icons.pin_outlined),
        title: const Text('PIN değiştir'), trailing: arrow, onTap: _pin),
      const Divider(height: 1),
      SwitchListTile(key: const ValueKey('account-face'), secondary: const Icon(Icons.fingerprint),
        title: Text('$_lock ile aç'),
        subtitle: Text(_supported == false ? 'Bu telefonda yüz veya parmak izi kayıtlı değil.'
            : _iphone ? 'PIN yazmadan giriş. Apple bunu “Geçiş anahtarı” olarak gösterir.' : 'PIN yazmadan giriş'),
        value: _quick, onChanged: supported || _quick ? _face : null),
    ]));
  }
}

class _Field {
  const _Field(this.id, this.label, {this.initial = '', required this.rule});
  final String id, label, initial;
  final String? Function(String value) rule;
}

/// One small form: checks the fields, saves, and stays open on an error.
class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.title, required this.help, required this.fields, required this.button, required this.save});
  final String title, help, button;
  final List<_Field> fields;
  final Future<String?> Function(List<String>) save;
  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final _text = [for (final f in widget.fields) TextEditingController(text: f.initial)];
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final t in _text) { t.dispose(); }
    super.dispose();
  }

  Future<void> _save() async {
    final values = [for (final t in _text) t.text.trim()];
    for (var i = 0; i < values.length; i++) {
      final wrong = widget.fields[i].rule(values[i]);
      if (wrong != null) return setState(() => _error = wrong);
    }
    setState(() { _busy = true; _error = null; });
    try {
      final done = await widget.save(values);
      if (mounted) Navigator.pop(context, done);
    } on FormatException catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.message; });
    } catch (_) {
      if (mounted) setState(() { _busy = false; _error = 'Sunucuya ulaşılamadı. Tekrar deneyin.'; });
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(widget.title, style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 4),
      Text(widget.help, style: TextStyle(color: context.nohut.muted)),
      for (final (i, f) in widget.fields.indexed) ...[
        const SizedBox(height: 12),
        TextField(key: ValueKey('edit-${f.id}'), controller: _text[i], autofocus: i == 0, autocorrect: false,
          onSubmitted: (_) { if (i == widget.fields.length - 1 && !_busy) _save(); },
          decoration: InputDecoration(labelText: f.label)),
      ],
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Text(_error!, key: const ValueKey('edit-error'),
              style: TextStyle(color: context.nohut.danger, fontWeight: FontWeight.w700))),
      const SizedBox(height: 16),
      FilledButton(key: const ValueKey('edit-save'), onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Kaydediliyor…' : widget.button)),
    ]));
}
