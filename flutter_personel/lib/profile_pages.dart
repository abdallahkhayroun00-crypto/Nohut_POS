/// Bilgilerim and, for Yönetici, Personel Bilgileri with a copyable IBAN
/// (owner 2026-12-22). A photo is only a link; no file is uploaded.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nohut_core/photo_crop.dart';

import 'cloud_link.dart';
import 'photo_crop_page.dart';
import 'style.dart';

/// "2000-05-31" → "31.05.2000".
String profileDate(Object? iso) {
  final p = '${iso ?? ''}'.split('-');
  return p.length == 3 ? '${p[2]}.${p[1]}.${p[0]}' : '';
}

String ibanText(Object? iban) =>
    '${iban ?? ''}'.replaceAll(RegExp(r'\s'), '').replaceAllMapped(RegExp(r'.{4}(?=.)'), (m) => '${m[0]} ');

Future<void> copyText(BuildContext context, String text, String what) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(context)..clearSnackBars()..showSnackBar(SnackBar(content: Text('$what kopyalandı.')));
  }
}

/// Everyone's details for a Yönetici ({status, manage, mine, team}).
Future<Json> loadProfiles(CloudLink link) async {
  final r = await link.read('nohut_staff_profile_view', const {});
  if (r['status'] != 'ok') throw const FormatException('Bilgiler alınamadı.');
  return r;
}

class StaffPhoto extends StatelessWidget {
  const StaffPhoto({super.key, required this.url, required this.name, this.radius = 24});
  final String? url;
  final String name;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, size = radius * 2;
    final letter = Container(width: size, height: size, alignment: Alignment.center, color: nc.heading,
        child: Text(name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase(),
            style: TextStyle(color: Theme.of(context).colorScheme.surface, fontWeight: FontWeight.w800, fontSize: radius * .8)));
    final crop = photoCrop(url ?? ''), u = crop.url, at = Alignment(crop.x * 2 - 1, crop.y * 2 - 1);
    return ClipOval(child: SizedBox(width: size, height: size, child: u.isEmpty ? letter
        : Transform.scale(scale: crop.zoom, alignment: at, child: Image.network(u, width: size, height: size, fit: BoxFit.cover, alignment: at,
            // Other sites rarely allow reading their images; showing them is fine.
            webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
            errorBuilder: (_, _, _) => Transform.scale(scale: 1 / crop.zoom, alignment: at, child: letter)))));
  }
}

/// The signed-in person's own photo (or first letter) in a header.
class MyPhoto extends StatelessWidget {
  const MyPhoto({super.key, required this.link, required this.name, this.radius = 18});
  /// Null on the restaurant Wi-Fi: the first letter.
  final CloudLink? link;
  final String name;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final l = link;
    if (l == null) return StaffPhoto(url: null, name: name, radius: radius);
    return ValueListenableBuilder(valueListenable: l.card,
        builder: (_, _, _) => StaffPhoto(url: l.photo, name: l.shownName.isEmpty ? name : l.shownName, radius: radius));
  }
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, required this.link, required this.name});
  final CloudLink link;
  final String name;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  static const _keys = ['phone', 'email', 'iban', 'ibanName', 'emergencyName', 'emergencyPhone', 'photoUrl'];
  final _text = {for (final k in _keys) k: TextEditingController()};
  String? _birth, _error, _loadError;
  bool _ready = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final t in _text.values) { t.dispose(); }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final r = await loadProfiles(widget.link);
      final mine = r['mine'] is Map ? r['mine'] as Map : const {};
      if (!mounted) return;
      setState(() {
        _birth = mine['birthDate'] as String?;
        for (final k in _keys) { _text[k]!.text = k == 'iban' ? ibanText(mine[k]) : '${mine[k] ?? ''}'; }
        _ready = true;
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = e is FormatException ? e.message : 'Sunucuya ulaşılamadı.');
    }
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, firstDate: DateTime(1940), lastDate: DateTime(now.year - 13, 12, 31),
        initialDate: DateTime.tryParse(_birth ?? '') ?? DateTime(2000), helpText: 'Doğum günü');
    if (d != null && mounted) setState(() => _birth = d.toIso8601String().substring(0, 10));
  }

  Future<void> _save() async {
    final photo = _text['photoUrl']!.text.trim();
    if (photo.isNotEmpty && !photo.toLowerCase().startsWith('https://')) {
      return setState(() => _error = 'Resim linki https:// ile başlamalı.');
    }
    setState(() { _busy = true; _error = null; });
    try {
      final r = await widget.link.read('nohut_staff_profile_save', {
        'p_profile': {'birthDate': _birth, for (final k in _keys) k: _text[k]!.text.trim()}});
      if (!mounted) return;
      if (r['status'] == 'ok') {
        await widget.link.rememberCard(r['mine']);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bilgileriniz kaydedildi.')));
      } else {
        _error = r['status'] == 'invalid_iban' ? 'IBAN hatalı. TR ile başlayan 26 haneyi kontrol edin.'
            : 'Bir bilgi hatalı. Telefonu, e-postayı ve resim linkini kontrol edin.';
      }
    } catch (_) {
      _error = 'Sunucuya ulaşılamadı. Tekrar deneyin.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _field(String k, String label, IconData icon, {TextInputType? type, String? helper, bool upper = false}) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(key: ValueKey('profile-$k'), controller: _text[k], keyboardType: type, autocorrect: false,
      textCapitalization: upper ? TextCapitalization.characters : TextCapitalization.none,
      onChanged: k == 'photoUrl' ? (_) => setState(() {}) : null,
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon), helperText: helper, helperMaxLines: 3)));

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Bilgilerim')),
    body: !_ready
        ? Center(child: _loadError == null ? const CircularProgressIndicator()
            : Column(mainAxisSize: MainAxisSize.min, children: [Text(_loadError!), const SizedBox(height: 8),
                FilledButton(onPressed: _load, child: const Text('Tekrar dene'))]))
        : ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
            Row(children: [
              StaffPhoto(url: _text['photoUrl']!.text.trim(), name: widget.name, radius: 34),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.name, style: Theme.of(context).textTheme.titleLarge),
                Text('Bu bilgileri yalnız siz ve Yönetici görür.', style: TextStyle(color: context.nohut.muted)),
              ])),
            ]),
            const SizedBox(height: 10),
            Card(child: ListTile(key: const ValueKey('profile-birth'), leading: const Icon(Icons.cake_outlined),
              title: const Text('Doğum günü'), subtitle: Text(_birth == null ? 'Seçin' : profileDate(_birth)),
              trailing: const Icon(Icons.edit_calendar_outlined), onTap: _pickBirth)),
            _field('phone', 'Telefon', Icons.phone_outlined, type: TextInputType.phone),
            _field('email', 'E-posta', Icons.mail_outline, type: TextInputType.emailAddress),
            _field('iban', 'IBAN', Icons.account_balance_outlined, upper: true),
            _field('ibanName', 'IBAN sahibinin adı', Icons.person_outline),
            _field('emergencyName', 'Acil durumda aranacak kişi', Icons.contact_emergency_outlined),
            _field('emergencyPhone', 'Acil durum telefonu', Icons.phone_in_talk_outlined, type: TextInputType.phone),
            _field('photoUrl', 'Resim linki', Icons.link, type: TextInputType.url,
              helper: 'Resme uzun basıp “Resim adresini kopyala” deyin. Instagram ve LinkedIn linkleri bir süre sonra bozulabilir.'),
            if (_text['photoUrl']!.text.trim().toLowerCase().startsWith('https://'))
              Padding(padding: const EdgeInsets.only(top: 10), child: OutlinedButton.icon(key: const ValueKey('profile-crop'),
                onPressed: () async {
                  final link = await cropPhoto(context, _text['photoUrl']!.text.trim(), widget.name);
                  if (link != null && mounted) setState(() => _text['photoUrl']!.text = link);
                },
                icon: const Icon(Icons.crop_free), label: const Text('Yüzü Ortala'))),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 14), child: Text(_error!,
                key: const ValueKey('profile-error'), style: TextStyle(color: context.nohut.danger, fontWeight: FontWeight.w700))),
            const SizedBox(height: 18),
            FilledButton.icon(key: const ValueKey('profile-save'), onPressed: _busy ? null : _save,
                icon: const Icon(Icons.check), label: Text(_busy ? 'Kaydediliyor…' : 'Kaydet')),
          ]));
}

/// Yönetici: everyone's details, one tap copies the IBAN.
class TeamProfilesPage extends StatefulWidget {
  const TeamProfilesPage({super.key, required this.link});
  final CloudLink link;
  @override
  State<TeamProfilesPage> createState() => _TeamProfilesPageState();
}

class _TeamProfilesPageState extends State<TeamProfilesPage> {
  late Future<Json> _rows = loadProfiles(widget.link);

  Widget _line(IconData icon, String text, {Widget? action}) => text.trim().isEmpty ? const SizedBox.shrink()
      : Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
          Icon(icon, size: 18, color: context.nohut.muted), const SizedBox(width: 10), Expanded(child: Text(text)), ?action]));

  Widget _person(Json p) {
    String s(String k) => '${p[k] ?? ''}'.trim();
    final id = p['employeeId'] ?? p['username'], iban = s('iban'), name = s('name').isEmpty ? s('username') : s('name');
    final empty = ['birthDate', 'phone', 'email', 'iban', 'emergencyPhone'].every((k) => s(k).isEmpty);
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        StaffPhoto(url: s('photoUrl'), name: name, radius: 26), const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          Text(s('role'), style: TextStyle(color: context.nohut.muted)),
        ])),
      ]),
      if (empty) Padding(padding: const EdgeInsets.only(top: 10),
          child: Text('Henüz bilgi eklemedi.', style: TextStyle(color: context.nohut.muted))),
      _line(Icons.cake_outlined, profileDate(p['birthDate'])),
      _line(Icons.phone_outlined, s('phone'), action: IconButton(tooltip: 'Telefonu kopyala',
          onPressed: () => copyText(context, s('phone'), 'Telefon'), icon: const Icon(Icons.copy, size: 18))),
      _line(Icons.mail_outline, s('email'), action: IconButton(tooltip: 'E-postayı kopyala',
          onPressed: () => copyText(context, s('email'), 'E-posta'), icon: const Icon(Icons.copy, size: 18))),
      if (iban.isNotEmpty) ...[
        _line(Icons.account_balance_outlined, [ibanText(iban), if (s('ibanName').isNotEmpty) s('ibanName')].join('\n')),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(key: ValueKey('copy-iban-$id'), onPressed: () => copyText(context, iban, 'IBAN'),
            icon: const Icon(Icons.copy), label: const Text('IBAN’ı kopyala')),
      ],
      _line(Icons.contact_emergency_outlined, [s('emergencyName'), s('emergencyPhone')].where((x) => x.isNotEmpty).join(' · ')),
    ])));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Personel Bilgileri')),
    body: FutureBuilder<Json>(future: _rows, builder: (context, snap) {
      if (snap.hasError) {
        return Center(child: FilledButton(onPressed: () => setState(() => _rows = loadProfiles(widget.link)),
            child: const Text('Alınamadı. Tekrar dene')));
      }
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final team = [for (final p in (snap.data!['team'] as List? ?? const [])) if (p is Map) Map<String, dynamic>.from(p)];
      return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
        if (team.isEmpty) const Card(child: NohutEmpty(icon: Icons.badge_outlined, message: 'Gösterilecek personel yok.')),
        for (final p in team) _person(p),
      ]);
    }));
}
