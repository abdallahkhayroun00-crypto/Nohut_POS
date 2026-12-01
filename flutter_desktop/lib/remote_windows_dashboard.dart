import 'package:flutter/material.dart';

import 'remote_windows_supabase.dart';
import 'remote_windows_report.dart';
import 'remote_windows_payroll.dart';
import 'remote_windows_schedule.dart';

/// First owner-only read surface. A successful cloud fetch does not prove
/// the primary is online or its projections current.
class RemoteWindowsDashboard extends StatefulWidget {
  RemoteWindowsDashboard({super.key, required RemoteWindowsSupabase api})
      : loadOverview = api.overview, loadTeam = api.teamPerformance, loadSales = api.salesAnalytics, loadPayroll = api.payrollWeek, loadSchedule = api.teamSchedule;
  const RemoteWindowsDashboard.withLoader({super.key, required this.loadOverview, this.loadTeam, this.loadSales, this.loadPayroll, this.loadSchedule});
  final Future<RemoteJson> Function() loadOverview;
  final Future<RemoteJson> Function(String)? loadTeam, loadSales;
  final Future<RemoteJson> Function(String?)? loadPayroll;
  final Future<RemoteJson> Function(String, String)? loadSchedule;
  @override
  State<RemoteWindowsDashboard> createState() => _RemoteWindowsDashboardState();
}

class _RemoteWindowsDashboardState extends State<RemoteWindowsDashboard> {
  late Future<RemoteJson> _data;
  @override
  void initState() { super.initState(); _data = widget.loadOverview(); }
  void _refresh() {
    final next = Future<RemoteJson>.sync(widget.loadOverview);
    setState(() { _data = next; });
  }

  String _money(Object? raw) => raw is int ? '${(raw / 100).toStringAsFixed(2)} ₺' : '—';
  String _count(Object? raw) => raw is int && raw >= 0 ? '$raw' : '—';
  String _listCount(Object? raw) => raw is List && raw.every((x) => x is Map) ? '${raw.length}' : '—';
  String _total(Object? cash, Object? card) => cash is int && card is int ? _money(cash + card) : '—';
  // Preserve all 24 hour positions; a missing/malformed bucket is not zero.
  Widget _hourly(Object? raw) {
    if (raw is! List || raw.length != 24 ||
        !raw.every((v) => v is int && v >= 0)) {
      return const Text('Saatlik yoğunluk verisi henüz alınamadı.');
    }
    final hours = raw.cast<int>();
    final peak = hours.fold<int>(0, (a, b) => a > b ? a : b);
    if (peak == 0) return const Text('Bu gün için saatlik sipariş kaydı yok.');
    final hour = hours.indexOf(peak).toString().padLeft(2, '0');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('En yoğun saat $hour:00 · $peak sipariş'),
      const SizedBox(height: 8),
      SizedBox(height: 90, child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < 24; i++)
          Expanded(child: Tooltip(message: '${i.toString().padLeft(2, '0')}:00 · ${hours[i]}',
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 1),
              child: FractionallySizedBox(heightFactor: hours[i] / peak,
                child: ColoredBox(color: Theme.of(context).colorScheme.primary))))),
      ])),
      const Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('00:00'), Text('12:00'), Text('23:00'),
      ]),
    ]);
  }

  Widget _team(Object? raw) {
    if (raw is! Map) return const Text('Ekip verisi henüz alınamadı.');
    final minutes = raw['actualMinutes'];
    final worked = minutes is int && minutes >= 0
        ? '${minutes ~/ 60} sa ${minutes % 60} dk' : '—';
    return Wrap(spacing: 12, runSpacing: 12, children: [
      _metric('Planlı personel', _listCount(raw['planned'])),
      _metric('Çalışılan süre', worked),
    ]);
  }

  Widget _accounts(Object? raw) {
    if (raw is! List || !raw.every((v) => v is Map)) {
      return const Text('Açık hesap verisi henüz alınamadı.');
    }
    final accounts = raw.cast<Map>();
    final known = accounts.every((v) => v['dueCents'] is int);
    final due = known
        ? accounts.fold<int>(0, (sum, v) => sum + (v['dueCents'] as int))
        : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _metric('Açık hesap kalan tutarı', _money(due)),
      const Text('Açık hesap bakiyesi tahsilat veya kâr değildir.'),
      if (accounts.isEmpty) const Text('Gösterilecek açık hesap yok.'),
      for (final account in accounts)
        ListTile(
          title: Text(account['source'] == 'Masa' && account['table'] is int
            ? 'Masa ${account['table']}'
            : '${account['source'] ?? '—'} #${account['dailyNumber'] ?? '—'}'),
          subtitle: Text('Toplam: ${_money(account['totalCents'])} · Ödenen: ${_money(account['paidCents'])}'),
          trailing: Text('Kalan: ${_money(account['dueCents'])}'),
        ),
    ]);
  }

  Widget _employees(Object? raw) {
    if (raw is! List || !raw.every((v) => v is Map)) {
      return const Text('Personel verisi henüz alınamadı.');
    }
    final employees = raw.cast<Map>();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (employees.isEmpty) const Text('Gösterilecek personel kaydı yok.'),
      for (final employee in employees)
        ListTile(title: Text(employee['name'] is String ? employee['name'] as String : '—'),
          trailing: Text(switch (employee['active']) {
            true => 'Aktif', false => 'Pasif', _ => '—',
          })),
      if (widget.loadTeam == null)
        const Text('Personel performansı bu bulut görünümünde henüz hesaplanmıyor.'),
    ]);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<RemoteJson>(
    future: _data,
    builder: (context, snap) {
      final d = snap.connectionState == ConnectionState.done && !snap.hasError
          ? snap.data : null;
      final orders = d?['orders'] is List ? (d!['orders'] as List).whereType<Map>() : const <Map>[];
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Row(children: [
            Expanded(child: Text('Dashboard', style: Theme.of(context).textTheme.headlineMedium)),
            OutlinedButton.icon(onPressed: snap.connectionState == ConnectionState.waiting ? null : _refresh,
              icon: const Icon(Icons.refresh), label: const Text('Yenile')),
          ]),
          const SizedBox(height: 12),
          const Text('Bulut verisi · Ana kasanın canlılığı ve veri güncelliği henüz doğrulanmadı.'),
          const SizedBox(height: 12),
          if (snap.connectionState == ConnectionState.waiting)
            const Center(child: CircularProgressIndicator())
          else if (d == null)
            const Text('Veriler alınamadı. Bağlantıyı kontrol edin veya yeniden giriş yapın.')
          else ...[
            Text('İş günü: ${d['day'] ?? '—'}'),
            Wrap(spacing: 12, runSpacing: 12, children: [
              _metric('Toplam yerel tahsilat', _total(d['cashCents'], d['cardCents'])),
              _metric('Nakit', _money(d['cashCents'])),
              _metric('Kart', _money(d['cardCents'])),
              _metric('Siparişler', _count(d['orderCount'])),
              _metric('Aktif masa', _count(d['activeTables'])),
              _metric('Açık hesap', _listCount(d['openAccounts'])),
            ]),
            const SizedBox(height: 16),
            const Text('Ekip · Mesai', style: TextStyle(fontWeight: FontWeight.bold)),
            _team(d['team']),
            if (widget.loadSchedule != null && d['day'] is String &&
                DateTime.tryParse(d['day'] as String) != null)
              OutlinedButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => RemoteWindowsSchedule(
                  businessDay: DateTime.parse(d['day'] as String), load: widget.loadSchedule!))),
                child: const Text('Ortak Vardiya Programı')),
            const SizedBox(height: 16),
            const Text('Saatlik yoğunluk', style: TextStyle(fontWeight: FontWeight.bold)),
            _hourly(d['hourly']),
            const SizedBox(height: 16),
            const Text('Son siparişler', style: TextStyle(fontWeight: FontWeight.bold)),
            if (d['orders'] is! List)
              const Text('Sipariş verisi henüz alınamadı.')
            else if (orders.isEmpty)
              const Text('Gösterilecek sipariş yok veya henüz eşitlenmedi.'),
            for (final o in orders)
              ListTile(
                title: Text('${o['dailyNumber'] ?? '—'} · ${o['source'] ?? '—'}'),
                subtitle: Text('${o['status'] ?? '—'}'),
                trailing: Text(_money(o['totalCents'])),
              ),
            const SizedBox(height: 16),
            const Text('Finans · Açık hesaplar', style: TextStyle(fontWeight: FontWeight.bold)),
            _accounts(d['openAccounts']),
            const SizedBox(height: 16),
            const Text('Personel listesi', style: TextStyle(fontWeight: FontWeight.bold)),
            _employees(d['employees']),
            if (widget.loadPayroll != null)
              OutlinedButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => RemoteWindowsPayroll(load: widget.loadPayroll!))),
                child: const Text('Haftalık Maaş Ödemeleri')),
            if (widget.loadTeam != null)
              OutlinedButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => RemoteWindowsReport(team: true, load: widget.loadTeam!))),
                child: const Text('Ekip Performansı')),
            if (widget.loadSales != null)
              OutlinedButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => RemoteWindowsReport(team: false, load: widget.loadSales!))),
                child: const Text('Satış Analizi')),
          ],
        ],
      );
    },
  );

  Widget _metric(String label, String value) => Card(
    child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label), const SizedBox(height: 6), Text(value, style: const TextStyle(fontSize: 22)),
      ],
    )),
  );
}
