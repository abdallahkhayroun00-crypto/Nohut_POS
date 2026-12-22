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
/// Owner 2026-12-20: Yönetici access and a Yönetici's new device are
/// approved only on the Nohut POS (which then shows a one-time code).
bool posOnlyRequest(Map<String, dynamic> r) =>
    '${r['kind'] ?? 'account'}' != 'account' || r['role'] == 'Yönetici';

String linkDecisionText(String status, String username) => switch (status) {
      'pos_only' => 'Yönetici girişini yalnız Nohut POS onaylar.',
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
    try {
      final status = await widget.link.decideLink(id, approve: approve, role: roles[id] ?? '${r['role']}');
      note = linkDecisionText(status, '${r['username']}');
    } catch (_) {
      note = 'Bağlantı yok, tekrar deneyin.';
    } finally {
      busy.remove(id);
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
                '${r['role']} olarak giriş istiyor',
                if (label.isNotEmpty) label,
                if (_time(r['requestedAt']).isNotEmpty) _time(r['requestedAt']),
              ].join(' · '), style: TextStyle(color: nc.muted, fontSize: 13)),
            ])),
            const NohutPill('Bekliyor', tone: NohutTone.warning),
          ]),
          const SizedBox(height: 12),
          if (posOnlyRequest(r))
            Text(r['kind'] == 'pin_reset' || r['kind'] == 'device'
                ? 'Yeni Yönetici cihazı: yalnız Nohut POS onaylar ve giriş kodunu gösterir.'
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
            const SizedBox(width: 10),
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

