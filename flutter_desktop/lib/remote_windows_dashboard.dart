import 'package:flutter/material.dart';

import 'remote_windows_supabase.dart';

/// First owner-only read surface. A successful cloud fetch does not prove
/// the primary is online or its projections current.
class RemoteWindowsDashboard extends StatefulWidget {
  RemoteWindowsDashboard({super.key, required RemoteWindowsSupabase api})
      : loadOverview = api.overview;
  const RemoteWindowsDashboard.withLoader({super.key, required this.loadOverview});
  final Future<RemoteJson> Function() loadOverview;
  @override
  State<RemoteWindowsDashboard> createState() => _RemoteWindowsDashboardState();
}

class _RemoteWindowsDashboardState extends State<RemoteWindowsDashboard> {
  late Future<RemoteJson> _data;
  @override
  void initState() { super.initState(); _data = widget.loadOverview(); }
  void _refresh() => setState(() => _data = widget.loadOverview());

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
