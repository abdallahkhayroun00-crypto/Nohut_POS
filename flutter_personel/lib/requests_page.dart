/// Ayarlar › Talepler (owner 2026-12-20): everything that waits for a
/// manager in one place, in the PWA and the APK.
///
/// * Yeni cihaz girişleri: approve (with the role) or reject. Same server
///   rules as the banner and the Nohut POS dialog.
/// * Haftalık mesai gönderimleri: staff send their week; by the business
///   rule Mesai/Vardiya need no approval, so this is a read-only list with
///   the hours, for the manager to see who sent and who did not.
library;

import 'dart:async';


import 'tr.dart';
import 'cloud_link.dart';
import 'style.dart';

typedef Json = Map<String, dynamic>;

/// Turkish text for a decide result (shared by the page and the banner).
/// Owner 2026-12-22: a Yönetici's new phone may be accepted here too (then a
/// one-time code appears); a new Yönetici account and a new PIN only on the
/// Nohut POS.
bool posOnlyRequest(Map<String, dynamic> r) => switch (r['kind'] ?? 'account') {
      'device' => false,
      'account' => r['role'] == 'Yönetici',
      _ => true,
    };

/// Countries the server may name; others stay as sent.
const _countries = {'Türkiye', 'Fransa', 'Almanya', 'Suriye', 'Fas', 'Cezayir'};

/// "Samsung SM-A546B · Android 14 · Türkiye": app or website, and the place.
class RequestOrigin extends StatelessWidget {
  const RequestOrigin(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final at = label.lastIndexOf(' · Yer: ');
    final placed = at < 0 ? null : label.substring(at + 8);
    final parts = (at < 0 ? label : label.substring(0, at)).split(' · ').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return const SizedBox.shrink();
    final app = parts.first == 'APK' || parts.first == 'Android';
    final country = placed?.split(', ').last;
    final city = placed == null || !placed.contains(', ') ? null : placed.substring(0, placed.lastIndexOf(', '));
    Widget row(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(children: [
        Icon(icon, size: 17, color: nc.muted),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: nc.muted, fontSize: 13))),
      ]),
    );
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      row(app ? Icons.android : Icons.language, [
        switch (parts.first) { 'APK' => tr('Android uygulaması'), 'PWA' => tr('Ana ekrandaki uygulama (PWA)'), 'Web' => tr('Web sitesi'), _ => parts.first },
        ...parts.skip(1),
      ].join(' · ')),
      if (placed != null) row(Icons.place_outlined, '${city == null ? '' : '$city, '}${_countries.contains(country) ? tr(country!) : country} ${tr('(yaklaşık)')}'),
    ]);
  }
}

/// The six digits, large and always left to right.
class DeviceCodeBox extends StatelessWidget {
  const DeviceCodeBox(this.code, {super.key});
  final String code;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      decoration: BoxDecoration(color: nc.successSoft, borderRadius: BorderRadius.circular(16)),
      child: FittedBox(fit: BoxFit.scaleDown, child: Text('${code.substring(0, 3)} ${code.substring(3)}',
          key: const ValueKey('device-code-value'), textDirection: TextDirection.ltr,
          style: TextStyle(fontSize: 44, fontWeight: FontWeight.w900, letterSpacing: 6, color: nc.heading))),
    );
  }
}

/// After Onayla on a Yönetici's new phone: read this code out to them. Shown
/// once, valid 10 minutes and 5 tries (the same rule as on the Nohut POS).
Future<void> showDeviceCode(BuildContext context, String username, String code) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (d) {
    final nc = d.nohut;
    return AlertDialog(
      key: const ValueKey('device-code-dialog'),
      icon: Icon(Icons.verified_user_outlined, size: 40, color: nc.success),
      title: Text('$username onaylandı', textAlign: TextAlign.center),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Yeni telefona bu kodu yazın:', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        DeviceCodeBox(code),
        const SizedBox(height: 12),
        Text('10 dakika geçerli · 5 deneme hakkı', textAlign: TextAlign.center, style: TextStyle(color: nc.muted, fontSize: 13)),
      ]),
      actions: [FilledButton(key: const ValueKey('device-code-close'), onPressed: () => Navigator.pop(d), child: const Text('Tamam'))],
    );
  },
);

String linkDecisionText(String status, String username) => switch (status) {
      'pos_only' => 'Bu isteği yalnız Nohut POS onaylar.',
      'approved' => '$username onaylandı. Telefonda giriş birkaç saniye içinde açılır.',
      'rejected' => '$username reddedildi.',
      'forbidden' => 'Yönetici yetkisini yalnızca işletme sahibi veya bir Yönetici verebilir.',
      'username_taken' => '$username adı zaten bir hesapta. Bu isteği reddedin; o kişi kendi PIN’iyle girer.',
      'employee_already_linked' => 'Bu çalışan başka bir hesaba bağlı.',
      'not_found' || 'expired' => 'Bu istek artık yok.',
      _ => 'Kaydedilemedi ($status).',
    };

class RequestsPage extends StatefulWidget {
  const RequestsPage({super.key, required this.link, this.payroll, this.poll = const Duration(seconds: 8)});
  final CloudLink link;

  /// How often the device list refreshes; zero turns it off (renders).
  final Duration poll;

  /// The cloud payroll week (`ownerPayroll`); null hides the Mesai part.
  final Future<Json> Function(String? weekStart)? payroll;

  @override
  State<RequestsPage> createState() => _RequestsPageState();
}

class _RequestsPageState extends State<RequestsPage> {
  List<Json> devices = const [];
  List<Json> weeks = const [];
  String? deviceError, weekError, note, weekStart;
  bool loading = true;
  final busy = <String>{};
  final roles = <String, String>{};
  Timer? _timer;
  bool _loadingRequests = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    if (widget.poll > Duration.zero) {
      _timer = Timer.periodic(widget.poll, (_) => unawaited(_load(quiet: true)));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!mounted || _loadingRequests) return;
    _loadingRequests = true;
    if (!quiet) setState(() => loading = true);
    try {
      final next = await widget.link.linkRequests();
      if (mounted) setState(() { devices = next; deviceError = null; });
    } on FormatException catch (e) {
      if (mounted) setState(() => deviceError = e.message);
    } catch (_) {
      if (mounted) setState(() => deviceError = 'Bağlantı yok. Tekrar deneyin.');
    }
    final p = widget.payroll;
    if (p != null && !quiet) {
      try {
        final r = await p(null);
        if (mounted) {
          setState(() {
            weekStart = r['weekStart'] is String ? r['weekStart'] as String : null;
            weeks = [for (final x in (r['rows'] is List ? r['rows'] as List : const [])) if (x is Map) Map<String, dynamic>.from(x)];
            weekError = null;
          });
        }
      } on FormatException catch (e) {
        if (mounted) setState(() => weekError = e.message);
      } catch (_) {
        if (mounted) setState(() => weekError = 'Mesai bilgisi alınamadı.');
      }
    }
    _loadingRequests = false;
    if (mounted && !quiet) setState(() => loading = false);
  }

  Future<void> _decide(Json r, bool approve) async {
    final id = '${r['requestId']}';
    if (!approve) {
      final go = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
        title: const Text('İsteği reddet'),
        content: Text('${r['username']} bu cihazdan giriş yapamaz. Reddedilsin mi?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Reddet')),
        ],
      ));
      if (go != true || !mounted) return;
    }
    setState(() { busy.add(id); note = null; });
    String? code;
    try {
      final done = await widget.link.decideLink(id, approve: approve, role: roles[id] ?? '${r['role']}');
      code = done.code;
      if (code == null) note = linkDecisionText(done.status, '${r['username']}');
    } catch (_) {
      note = 'Bağlantı yok, tekrar deneyin.';
    } finally {
      busy.remove(id);
      if (mounted) setState(() {});
      if (code != null && mounted) unawaited(showDeviceCode(context, '${r['username']}', code));
      await _load(quiet: true);
      if (mounted) setState(() {});
    }
  }

  static String _time(Object? iso) {
    final t = DateTime.tryParse('$iso')?.toUtc().add(const Duration(hours: 3));
    if (t == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.day)}.${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
  }

  static String _hours(Object? minutes) {
    final m = minutes is num ? minutes.toInt() : 0;
    return '${m ~/ 60} sa ${(m % 60).toString().padLeft(2, '0')} dk';
  }

  Widget _deviceCard(BuildContext context, Json r) {
    final nc = context.nohut;
    final id = '${r['requestId']}';
    final role = roles[id] ?? '${r['role']}';
    final working = busy.contains(id);
    final label = '${r['label'] ?? ''}';
    return Card(
      key: ValueKey('request-device-$id'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            CircleAvatar(backgroundColor: nc.successSoft, foregroundColor: nc.heading,
                child: const Icon(Icons.phone_android)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r['username']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
              Text([
                if (r['kind'] == 'device') ...['Yönetici', 'yeni telefon'] else '${r['role']} olarak giriş istiyor',
                if (_time(r['requestedAt']).isNotEmpty) _time(r['requestedAt']),
              ].join(' · '), style: TextStyle(color: nc.muted, fontSize: 13)),
            ])),
            const NohutPill('Bekliyor', tone: NohutTone.warning),
          ]),
          RequestOrigin(label),
          const SizedBox(height: 12),
          if (r['kind'] == 'device')
            Text('Onaylayınca 6 haneli bir kod çıkar. O kodu yeni telefona yazın. Tanımıyorsanız reddedin.',
                key: ValueKey('request-device-note-$id'),
                style: TextStyle(color: nc.muted, fontSize: 13))
          else if (posOnlyRequest(r))
            Text(r['kind'] == 'pin_reset'
                ? 'Yeni cihaz ve yeni PIN: yalnız Nohut POS onaylar ve giriş kodunu gösterir.'
                : 'Yönetici yetkisini yalnız Nohut POS verir. Buradan yalnız reddedebilirsiniz.',
                key: ValueKey('request-pos-only-$id'),
                style: TextStyle(color: nc.muted, fontSize: 13))
          else
            DropdownButtonFormField<String>(
              key: ValueKey('request-role-$id'),
              initialValue: const ['Personel', 'Müdür'].contains(role) ? role : 'Personel',
              decoration: const InputDecoration(labelText: 'Yetki', isDense: true),
              items: [for (final x in const ['Personel', 'Müdür']) DropdownMenuItem(value: x, child: Text(x == 'Personel' ? 'Personel¦kişi' : x))],
              onChanged: working ? null : (v) => setState(() => roles[id] = v ?? role),
            ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: OutlinedButton(
              key: ValueKey('request-reject-$id'),
              onPressed: working ? null : () => _decide(r, false),
              child: const Text('Reddet'))),
            if (!posOnlyRequest(r)) const SizedBox(width: 10),
            if (!posOnlyRequest(r)) Expanded(child: FilledButton.icon(
              key: ValueKey('request-approve-$id'),
              onPressed: working ? null : () => _decide(r, true),
              icon: working
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check),
              label: const Text('Onayla'))),
          ]),
        ]),
      ),
    );
  }

  Widget _empty(BuildContext context, IconData icon, String text) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Row(children: [
        Icon(icon, color: context.nohut.muted),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: TextStyle(color: context.nohut.muted))),
      ]),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final sent = weeks.where((w) => w['submissionStatus'] == 'Gönderildi').toList();
    final waiting = weeks.where((w) => w['active'] != false && w['submissionStatus'] != 'Gönderildi').toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Talepler'), actions: [
        IconButton(tooltip: 'Yenile', onPressed: loading ? null : _load, icon: const Icon(Icons.sync)),
      ]),
      body: RefreshIndicator(
        onRefresh: _load,
        child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (loading) const LinearProgressIndicator(),
            if (note != null) Card(
              key: const ValueKey('requests-note'),
              color: nc.successSoft,
              child: ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(note!, style: const TextStyle(fontWeight: FontWeight.w600)),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => note = null)),
              )),
            NohutSection('Yeni cihaz girişleri${devices.isEmpty ? '' : ' · ${devices.length}'}'),
            if (deviceError != null)
              _empty(context, Icons.lock_outline, deviceError!)
            else if (devices.isEmpty)
              _empty(context, Icons.verified_outlined, 'Bekleyen cihaz isteği yok. Yeni biri giriş isteyince burada ve ekranın altında görünür.')
            else
              for (final r in devices) _deviceCard(context, r),
            if (widget.payroll != null) ...[
              NohutSection('Haftalık mesai gönderimleri', subtitle: weekStart == null ? null : 'Hafta başı ${_time('${weekStart}T00:00:00Z').split(' ').first}'),
              if (weekError != null)
                _empty(context, Icons.cloud_off_outlined, weekError!)
              else if (weeks.isEmpty)
                _empty(context, Icons.event_note_outlined, 'Bu hafta için kayıt yok.')
              else
                Card(child: Column(children: [
                  for (final w in [...sent, ...waiting])
                    ListTile(
                      key: ValueKey('request-week-${w['employeeId']}'),
                      leading: Icon(w['submissionStatus'] == 'Gönderildi' ? Icons.mark_email_read_outlined : Icons.hourglass_empty,
                          color: w['submissionStatus'] == 'Gönderildi' ? nc.success : nc.muted),
                      title: Text('${w['employeeName'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(w['submissionStatus'] == 'Gönderildi'
                          ? 'Gönderdi · ${_time(w['submittedAt'])}'
                          : 'Henüz göndermedi'),
                      trailing: Text(_hours(w['workedMinutes']), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                ])),
              Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                'Mesai ve vardiya onay beklemez; personel kaydeder, burada kim gönderdi görünür. Düzeltme Personel › Mesai’den yapılır.',
                style: TextStyle(color: nc.muted, fontSize: 12))),
            ],
          ],
        ))),
      ),
    );
  }
}

