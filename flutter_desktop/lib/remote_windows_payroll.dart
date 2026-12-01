import 'package:flutter/material.dart';
import 'remote_windows_supabase.dart';

/// Read-only payroll: preserve historical server amounts and status.
class RemoteWindowsPayroll extends StatefulWidget {
  const RemoteWindowsPayroll({super.key, required this.load});
  final Future<RemoteJson> Function(String?) load;
  @override
  State<RemoteWindowsPayroll> createState() => _RemoteWindowsPayrollState();
}

class _RemoteWindowsPayrollState extends State<RemoteWindowsPayroll> {
  String? _week;
  late Future<RemoteJson> _result = widget.load(null);
  String _money(Object? v) => v is int ? '${(v / 100).toStringAsFixed(2)} ₺' : '—';
  String _duration(Object? v) => v is int && v >= 0 ? '${v ~/ 60} sa ${v % 60} dk' : '—';
  String _date(DateTime d) => d.toIso8601String().substring(0, 10);
  void _select(String? week) => setState(() {
    _week = week;
    _result = widget.load(week);
  });
  String _method(Object? v) => switch (v) {
    'nakit' || 'Nakit' => 'Nakit',
    'havale' || 'Havale' || 'Havale/EFT' => 'Havale/EFT',
    'karma' || 'Karma' => 'Karma',
    _ => v is String ? v : '—',
  };
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Haftalık Maaş Ödemeleri')),
    body: ListView(padding: const EdgeInsets.all(24), children: [
      const Text('Salt okunur · Tutarlar Windows maaş kayıtlarından gelir.'),
      OutlinedButton(onPressed: () => _select(_week), child: const Text('Yenile')),
      FutureBuilder<RemoteJson>(future: _result, builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        final result = snap.data;
        if (snap.hasError || result == null || result['ok'] != true) {
          return const Text('Maaş raporu alınamadı veya yetki yok.');
        }
        final week = result['weekStart'];
        final date = week is String ? DateTime.tryParse(week) : null;
        if (date == null || _date(date) != week || date.weekday != DateTime.monday ||
            (_week != null && week != _week)) {
          return const Text('Maaş haftası doğrulanamadı.');
        }
        final meta = result['syncMeta'];
        final rows = result['rows'];
        final payments = result['payments'];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton(onPressed: () => _select(_date(date.subtract(const Duration(days: 7)))), child: const Text('Önceki hafta')),
            Text('$week – ${_date(date.add(const Duration(days: 6)))}'),
            OutlinedButton(onPressed: () => _select(_date(date.add(const Duration(days: 7)))), child: const Text('Sonraki hafta')),
          ]),
          if (meta is! Map || meta['stale'] != false)
            const Text('Senkronizasyon güncelliği doğrulanmadı; ödeme kararı için ana kayıtları kontrol edin.'),
          Text('Kaynak revizyonu: ${meta is Map ? meta['sourceRevision'] ?? '—' : '—'}'),
          Text('Hesaplanma: ${meta is Map ? meta['calculatedAt'] ?? '—' : '—'}'),
          const SizedBox(height: 12),
          if (rows is! List || !rows.every((r) => r is Map))
            const Text('Maaş satırları alınamadı.')
          else if (rows.isEmpty)
            const Text('Bu hafta için maaş kaydı bulunamadı.')
          else
            for (final row in rows.cast<Map>())
              Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${row['name'] ?? '—'}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text('${_duration(row['minutes'])} · ${row['financialStatus'] ?? '—'}'),
                  if (row['rateComplete'] == false) const Text('Geçmiş ücret kaydı eksik.'),
                  Text('Hak ediş: ${_money(row['earnedCents'])} · Ödenen: ${_money(row['paidCents'])}'),
                  Text('Kalan: ${_money(row['remainingCents'])} · Avans: ${_money(row['advanceCents'])}'),
                ],
              ))),
          const SizedBox(height: 16),
          const Text('Ödeme geçmişi', style: TextStyle(fontWeight: FontWeight.bold)),
          if (payments is! List || !payments.every((p) => p is Map))
            const Text('Ödeme geçmişi alınamadı.')
          else if (payments.isEmpty)
            const Text('Gösterilecek ödeme kaydı yok.')
          else
            for (final p in payments.cast<Map>())
              ListTile(title: Text('${p['employeeName'] ?? '—'} · ${p['kind'] ?? '—'}'),
                subtitle: Text('${p['paidOn'] ?? '—'} · ${_method(p['method'])}\nNakit: ${_money(p['cashCents'])} · Havale: ${_money(p['bankCents'])}'),
                trailing: Text(_money(p['amountCents']))),
        ]);
      }),
    ]),
  );
}
