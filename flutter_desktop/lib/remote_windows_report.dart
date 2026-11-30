import 'package:flutter/material.dart';
import 'remote_windows_supabase.dart';

/// Read-only report viewer. Snapshots are not evidence of a live cashier.
class RemoteWindowsReport extends StatefulWidget {
  const RemoteWindowsReport({super.key, required this.team, required this.load});
  final bool team;
  final Future<RemoteJson> Function(String) load;
  @override
  State<RemoteWindowsReport> createState() => _RemoteWindowsReportState();
}
class _RemoteWindowsReportState extends State<RemoteWindowsReport> {
  late String _range = widget.team ? 'day' : 'week';
  late Future<RemoteJson> _result = widget.load(_range);
  void _select(String range) => setState(() {
    _range = range;
    _result = widget.load(range);
  });
  String _count(Object? value) => value is int && value >= 0 ? '$value' : '—';
  String _money(Object? value) => value is int ? '${(value / 100).toStringAsFixed(2)} ₺' : '—';
  String _minutes(Object? value) => value is int && value >= 0
      ? '${value ~/ 60} sa ${value % 60} dk' : '—';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.team ? 'Ekip Performansı' : 'Satış Analizi')),
    body: ListView(padding: const EdgeInsets.all(24), children: [
      Wrap(spacing: 8, children: [
        for (final entry in (widget.team
            ? const {'day':'Bugün','week':'Bu Hafta','month':'Bu Ay'}
            : const {'today':'Bugün','week':'Bu Hafta','last4':'Son 4 Hafta','month':'Bu Ay'}).entries)
          ChoiceChip(label: Text(entry.value), selected: _range == entry.key,
            onSelected: (_) => _select(entry.key)),
        OutlinedButton(onPressed: () => _select(_range), child: const Text('Yenile')),
      ]),
      const SizedBox(height: 12),
      const Text('Windows kaynaklı bulut raporu · Canlılık doğrulanmadı.'),
      FutureBuilder<RemoteJson>(future: _result, builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        if (snap.hasError || !snap.hasData) return const Text('Rapor alınamadı veya yetki yok.');
        final response = snap.data!;
        final report = response[widget.team ? 'team' : 'sales'];
        final meta = response['syncMeta'];
        if (report is! Map || meta is! Map || meta['hasData'] != true ||
            report['range'] != _range || meta['range'] != _range) {
          return const Text('Bu dönem için bulut raporu henüz alınamadı.');
        }
        final totals = report['totals'] is Map ? report['totals'] as Map : const {};
        final rows = report[widget.team ? 'people' : 'daily'];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Dönem: ${report['from'] ?? '—'} – ${report['to'] ?? '—'}'),
          Text('Hesaplanma: ${report['calculatedAt'] ?? '—'}'),
          Text('Kaynak revizyonu: ${meta['sourceRevision'] ?? '—'}'),
          ListTile(title: Text(widget.team ? 'Atanan sipariş tutarı' : 'Net tahsilat'),
            trailing: Text(_money(totals[widget.team ? 'salesCents' : 'netCents']))),
          if (widget.team)
            ListTile(title: const Text('Mesai'), trailing: Text(_minutes(totals['workedMinutes'])))
          else ...[
            ListTile(title: const Text('Nakit'), trailing: Text(_money(totals['cashCents']))),
            ListTile(title: const Text('Kart'), trailing: Text(_money(totals['cardCents']))),
            ListTile(title: const Text('İade'), trailing: Text(_money(totals['refundCents']))),
            const Text('Tahsilat net kâr değildir.'),
          ],
          if (rows is! List || !rows.every((v) => v is Map))
            const Text('Rapor satırları alınamadı.')
          else if (rows.isEmpty)
            const Text('Gösterilecek kayıt yok.')
          else
            for (final row in rows.cast<Map>())
              ListTile(
                title: Text('${row[widget.team ? 'name' : 'day'] ?? '—'}'),
                subtitle: Text(widget.team
                  ? '${_count(row['orders'])} sipariş · ${_count(row['additions'])} ek · ${_minutes(row['workedMinutes'])}'
                  : '${_count(row['orderCount'])} sipariş'),
                trailing: Text(_money(row[widget.team ? 'salesCents' : 'netCents'])),
              ),
          if (widget.team)
            const Text('Sipariş tutarı tahsilat değildir. Saatler Mesai kayıtlarından gelir.'),
        ]);
      }),
    ]),
  );
}
