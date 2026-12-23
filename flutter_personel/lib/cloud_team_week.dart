/// Yönetici Ana Sayfa "Vardiya & Mesai" (owner 2026-12-21): the whole team's
/// week at a glance from the cloud overview's `team.week` — plans (gold
/// outline), Mesai (green, open shifts live until now), hours and the pay
/// estimate per person. The Windows POS stays the authority for Maaş and for
/// correcting someone else's Mesai.
library;


import 'tr.dart';
import 'pos_api.dart' show Json, money;
import 'style.dart';
import 'work_page.dart' show WorkFormat;

class TeamWeekCard extends StatefulWidget {
  const TeamWeekCard({super.key, required this.overview, required this.day, this.loadDay, this.onOpenPayroll});
  final Json? overview;
  final String day;
  final Future<Json?> Function(String day)? loadDay;
  final VoidCallback? onOpenPayroll;
  @override
  State<TeamWeekCard> createState() => _TeamWeekCardState();
}

class _TeamWeekCardState extends State<TeamWeekCard> {
  int offset = 0;
  Json? other;
  bool busy = false;

  static Json? weekOf(Json? overview) {
    final team = overview?['team'];
    if (team is! Map) return null;
    final w = team['week'];
    return w is Map ? Map<String, dynamic>.from(w) : null;
  }

  Future<void> shift(int by) async {
    final next = offset + by;
    if (next > 0 || widget.loadDay == null) return;
    if (next == 0) {
      setState(() {offset = 0; other = null;});
      return;
    }
    setState(() => busy = true);
    Json? got;
    try {
      got = await widget.loadDay!(WorkFormat.addDays(widget.day, next * 7));
    } catch (_) {}
    if (!mounted) return;
    setState(() {busy = false; offset = next; other = got;});
  }

  @override
  Widget build(BuildContext context) {
    final week = weekOf(offset == 0 ? widget.overview : other);
    final people = [
      for (final p in (week?['people'] as List? ?? const []))
        if (p is Map) Map<String, dynamic>.from(p),
    ];
    int sum(String k) => people.fold(0, (n, p) => n + ((p[k] as num?)?.toInt() ?? 0));
    final earned = people.where((p) => p['earnedCents'] is num).fold<int>(0, (n, p) => n + (p['earnedCents'] as num).toInt());
    final missingRate = people.where((p) => p['earnedCents'] == null && ((p['workedMinutes'] as num?) ?? 0) > 0).length;
    final open = people.where((p) => p['open'] == true).length;
    final start = week?['start'] as String?;
    final end = week?['end'] as String?;
    final today = WorkFormat.iso(DateTime.now().toUtc().add(const Duration(hours: 3)));

    return Card(
      key: const ValueKey('team-week'),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 8, 14),
          decoration: const BoxDecoration(gradient: LinearGradient(
              colors: [NohutStyle.greenDeep, NohutStyle.green], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.event_available, color: Color(0xffe2c47e)),
              const SizedBox(width: 8),
              const Expanded(child: Text('Vardiya & Mesai', style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 18, color: Colors.white))),
              IconButton(key: const ValueKey('team-week-prev'), onPressed: busy ? null : () => shift(-1),
                  icon: const Icon(Icons.chevron_left, color: Colors.white), tooltip: 'Önceki hafta'),
              IconButton(key: const ValueKey('team-week-next'), onPressed: busy || offset == 0 ? null : () => shift(1),
                  icon: Icon(Icons.chevron_right, color: offset == 0 ? Colors.white38 : Colors.white), tooltip: 'Sonraki hafta'),
            ]),
            Text(start == null ? (busy ? 'Yükleniyor…' : 'Hafta bilgisi yok') : '${WorkFormat.day(start)} – ${WorkFormat.day(end!)}${offset == 0 ? ' · Bu hafta' : ''}',
                key: const ValueKey('team-week-range'), style: const TextStyle(color: Color(0xffd6eadf), fontSize: 12.5)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _HeadStat('Ekip Mesai', WorkFormat.hours(sum('workedMinutes')), key: const ValueKey('team-week-worked')),
              _HeadStat('Planlanan', WorkFormat.hours(sum('plannedMinutes'))),
              _HeadStat('Tahmini Maaş', missingRate > 0 && earned == 0 ? 'Ücret yok' : money(earned), key: const ValueKey('team-week-money')),
              _HeadStat('Şu an çalışan', '$open kişi'),
            ]),
          ]),
        ),
        if (people.isEmpty)
          Padding(padding: const EdgeInsets.all(14), child: Text(
              week == null ? 'Ekip bilgisi henüz eşitlenmedi.' : 'Bu hafta plan veya Mesai kaydı yok.',
              style: TextStyle(color: context.nohut.muted))),
        for (var i = 0; i < people.length; i++) _Person(p: people[i], accent: _accents[i % _accents.length], today: today),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
          child: Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const _Legend(plan: true), const _Legend(plan: false),
            Text('Tutar tahminidir; kesin Maaş ve Mesai düzeltmesi Nohut POS’ta.',
                style: TextStyle(color: context.nohut.muted, fontSize: 11.5)),
            if (widget.onOpenPayroll != null)
              TextButton.icon(key: const ValueKey('team-week-payroll'), onPressed: widget.onOpenPayroll,
                  icon: const Icon(Icons.payments_outlined, size: 18), label: const Text('Haftalık Maaş Ödemeleri')),
          ]),
        ),
      ]),
    );
  }
}

const _accents = [Color(0xff1F7A52), Color(0xffa58336), Color(0xff2E6F95), Color(0xff8A4F7D), Color(0xffB5643A)];

class _HeadStat extends StatelessWidget {
  const _HeadStat(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .1), borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white24)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(color: Color(0xffd6eadf), fontSize: 11)),
          Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
        ]),
      );
}

class _Legend extends StatelessWidget {
  const _Legend({required this.plan});
  final bool plan;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 18, height: 9, decoration: BoxDecoration(
            color: plan ? Colors.transparent : const Color(0xff1F7A52),
            border: plan ? Border.all(color: NohutStyle.gold, width: 1.6) : null,
            borderRadius: BorderRadius.circular(4))),
        const SizedBox(width: 4),
        Text(plan ? 'Vardiya (plan)' : 'Mesai', style: const TextStyle(fontSize: 11.5)),
      ]);
}

class _Person extends StatelessWidget {
  const _Person({required this.p, required this.accent, required this.today});
  final Json p;
  final Color accent;
  final String today;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final name = '${p['name'] ?? ''}';
    final worked = (p['workedMinutes'] as num?)?.toInt() ?? 0;
    final planned = (p['plannedMinutes'] as num?)?.toInt() ?? 0;
    final earned = p['earnedCents'];
    final days = p['days'] is Map ? Map<String, dynamic>.from(p['days'] as Map) : <String, dynamic>{};
    final keys = days.keys.toList()..sort();
    final initials = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).take(2).map((s) => upperTr(s[0])).join();
    return Container(
      key: ValueKey('team-week-person-${p['id']}'),
      margin: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: nc.outline),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CircleAvatar(radius: 17, backgroundColor: accent, child: Text(initials,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
              if (p['open'] == true) ...[
                const SizedBox(width: 6),
                const NohutPill('Çalışıyor', tone: NohutTone.success),
              ],
            ]),
            Text('Mesai ${WorkFormat.hours(worked)} · Plan ${WorkFormat.hours(planned)}',
                key: ValueKey('team-week-hours-${p['id']}'), style: TextStyle(color: nc.muted, fontSize: 12.5)),
          ])),
          Text(earned is num ? money(earned.toInt()) : 'Ücret belirlenmedi',
              key: ValueKey('team-week-money-${p['id']}'),
              style: TextStyle(fontWeight: FontWeight.w800, color: earned is num ? nc.heading : nc.muted,
                  fontSize: earned is num ? 15 : 12)),
        ]),
        const SizedBox(height: 8),
        ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(
          minHeight: 6,
          value: planned == 0 ? (worked > 0 ? 1 : 0) : (worked / planned).clamp(0, 1).toDouble(),
          color: accent, backgroundColor: accent.withValues(alpha: .14),
        )),
        const SizedBox(height: 8),
        for (final d in keys) _DayRow(day: d, data: days[d] as Map? ?? const {}, isToday: d == today),
      ]),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.day, required this.data, required this.isToday});
  final String day;
  final Map data;
  final bool isToday;
  @override
  Widget build(BuildContext context) {
    final plans = [for (final x in (data['plans'] as List? ?? const [])) if (x is Map) x];
    final shifts = [for (final x in (data['shifts'] as List? ?? const [])) if (x is Map) x];
    final nc = context.nohut;
    return Container(
      margin: const EdgeInsets.only(top: 3),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: isToday ? BoxDecoration(color: NohutStyle.goldSoft.withValues(alpha: .55), borderRadius: BorderRadius.circular(8)) : null,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 74, child: Text(WorkFormat.day(day).replaceFirst(RegExp(r' [A-ZÇŞĞÜÖİa-zçşğüöı]+$'), ''),
            style: TextStyle(fontSize: 12, fontWeight: isToday ? FontWeight.w800 : FontWeight.w600, color: isToday ? const Color(0xff3d300b) : nc.muted))),
        Expanded(child: plans.isEmpty && shifts.isEmpty
            ? Text('—', style: TextStyle(color: nc.muted, fontSize: 12))
            : Wrap(spacing: 5, runSpacing: 3, children: [
                for (final x in plans) _Chip('${x['start']}–${x['end']}${x['endsNextDay'] == true ? ' (+1)' : ''}', plan: true),
                for (final x in shifts) _Chip(x['open'] == true
                    ? '${x['start']}–şimdi · ${WorkFormat.hours(x['minutes'])}'
                    : '${x['start']}–${x['end']} · ${WorkFormat.hours(x['minutes'])}', plan: false),
              ])),
      ]),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.text, {required this.plan});
  final String text;
  final bool plan;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          gradient: plan ? null : const LinearGradient(colors: [Color(0xff1F7A52), Color(0xff2E9466)]),
          border: plan ? Border.all(color: NohutStyle.gold, width: 1.4) : null,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(text, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700,
            color: plan ? const Color(0xff7a5f1f) : Colors.white)),
      );
}
