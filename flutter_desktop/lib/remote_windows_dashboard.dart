import 'package:flutter/material.dart';

import 'remote_windows_supabase.dart';

/// First owner-only read surface. A successful cloud fetch does not prove
/// the primary is online or its projections current.
class RemoteWindowsDashboard extends StatefulWidget {
  const RemoteWindowsDashboard({super.key, required this.api});
  final RemoteWindowsSupabase api;
  @override
  State<RemoteWindowsDashboard> createState() => _RemoteWindowsDashboardState();
}

class _RemoteWindowsDashboardState extends State<RemoteWindowsDashboard> {
  late Future<RemoteJson> _data;
  @override
  void initState() { super.initState(); _data = widget.api.overview(); }
  void _refresh() => setState(() => _data = widget.api.overview());

  String _money(Object? raw) => raw is int ? '${(raw / 100).toStringAsFixed(2)} ₺' : '—';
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
              _metric('Nakit', _money(d['cashCents'])),
              _metric('Kart', _money(d['cardCents'])),
              _metric('Siparişler', '${d['orderCount'] ?? '—'}'),
            ]),
            const SizedBox(height: 16),
            const Text('Siparişler', style: TextStyle(fontWeight: FontWeight.bold)),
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
