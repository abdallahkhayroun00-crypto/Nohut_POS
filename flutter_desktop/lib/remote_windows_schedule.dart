import 'package:flutter/material.dart';
import 'remote_windows_supabase.dart';

/// Shared planned schedule only. Actual Mesai is never inferred from plans.
class RemoteWindowsSchedule extends StatefulWidget {
  const RemoteWindowsSchedule({super.key, required this.businessDay, required this.load});
  final DateTime businessDay;
  final Future<RemoteJson> Function(String, String) load;
  @override
  State<RemoteWindowsSchedule> createState() => _RemoteWindowsScheduleState();
}

class _RemoteWindowsScheduleState extends State<RemoteWindowsSchedule> {
  late DateTime _monday;
  late Future<RemoteJson> _result;
  String _day(DateTime d) => d.toIso8601String().substring(0, 10);
  @override
  void initState() {
    super.initState();
    final d = widget.businessDay;
    _monday = DateTime.utc(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));
    _result = _fetch();
  }
  Future<RemoteJson> _fetch() => widget.load(_day(_monday), _day(_monday.add(const Duration(days: 6))));
  void _move(int weeks) => setState(() {
    _monday = _monday.add(Duration(days: 7 * weeks));
    _result = _fetch();
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ortak Vardiya Programı')),
    body: ListView(padding: const EdgeInsets.all(24), children: [
      const Text('Planlanan vardiyalar · Mesai ve maaş hesabı değildir.'),
      Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        OutlinedButton(onPressed: () => _move(-1), child: const Text('Önceki hafta')),
        Text('${_day(_monday)} – ${_day(_monday.add(const Duration(days: 6)))}'),
        OutlinedButton(onPressed: () => _move(1), child: const Text('Sonraki hafta')),
        OutlinedButton(onPressed: () => _move(0), child: const Text('Yenile')),
      ]),
      FutureBuilder<RemoteJson>(future: _result, builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        final r = snap.data;
        if (snap.hasError || r == null) return const Text('Vardiya programı alınamadı veya yetki yok.');
        final from = _day(_monday), to = _day(_monday.add(const Duration(days: 6)));
        final plans = r['plans'], meta = r['syncMeta'];
        if (r['from'] != from || r['to'] != to || plans is! List ||
            !plans.every((p) => p is Map && p['date'] is String &&
                (p['date'] as String).compareTo(from) >= 0 &&
                (p['date'] as String).compareTo(to) <= 0)) {
          return const Text('Vardiya dönemi doğrulanamadı.');
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (meta is! Map || meta['stale'] != false)
            const Text('Senkronizasyon güncelliği doğrulanmadı.'),
          if (plans.isEmpty) const Text('Bu hafta için gösterilecek vardiya yok.'),
          for (var i = 0; i < 7; i++) ...[
            const Divider(),
            Text(_day(_monday.add(Duration(days: i))), style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final plan in plans.cast<Map>().where((p) => p['date'] == _day(_monday.add(Duration(days: i)))))
              ListTile(title: Text('${plan['employeeName'] ?? '—'}'),
                trailing: Text(plan['dayOff'] == true ? 'İzinli' :
                  '${plan['start'] ?? '—'} – ${plan['end'] ?? '—'}${plan['endsNextDay'] == true ? ' (+1)' : ''}')),
          ],
        ]);
      }),
    ]),
  );
}
