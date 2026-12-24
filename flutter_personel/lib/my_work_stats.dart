/// Owner 2026-12-21: on the Personel home, the signed-in employee's own hours
/// and pay this week and this month (from the 1st), the change against the
/// same days of last week / last month, last month's total and this week's
/// Vardiya vs Mesai as a small graph. Same calculation as the POS
/// (nohut_core work_stats). Only the session's own weeks are read.
library;

import 'package:nohut_core/work_stats.dart';

import 'tr.dart';
import 'pos_api.dart';
import 'style.dart';
import 'work_page.dart' show WorkFormat;

/// Entries from the own-week answers (cloud or Windows shape).
List<WorkEntry> myWorkEntries(Iterable<Json> weeks) {
  final out = <WorkEntry>[];
  for (final w in weeks) {
    final pay = w['pay'] is Map ? Map<String, dynamic>.from(w['pay'] as Map) : null;
    final eligible = pay != null && pay['payrollEligible'] != false;
    final type = eligible ? (pay['payType'] ?? (w['employee'] as Map?)?['payType']) : null;
    final rate = eligible ? (pay['rateCents'] ?? (w['employee'] as Map?)?['payRateCents']) : null;
    var fixedDone = false;
    for (final x in rows(w['work'])) {
      if (x['voided'] == true || x['date'] is! String) continue;
      final m = x['minutes'] is int ? x['minutes'] as int : 0;
      if (type == 'Haftalık Sabit' && rate is int) {
        out.add(WorkEntry('${x['date']}', m, 0));
        if (m > 0 && !fixedDone) { fixedDone = true; out.add(WorkEntry.fixed('${x['date']}', rate)); }
      } else {
        out.add(WorkEntry.hourly('${x['date']}', m, type == 'Saatlik' && rate is int ? rate : null));
      }
    }
  }
  return out;
}

/// What this week will bring (owner 2026-12-24): earned so far plus the plan
/// that is still ahead. Of today only what the plan has over the hours worked.
/// Null without a wage; [minutes] = planned time still ahead. A coming week
/// has no pay yet: it is counted with the wage of [wage], this week.
({int cents, int minutes})? expectedPay(Json week, String today, {Json? wage}) {
  final pay = wage?['pay'] is Map ? {...wage!['pay'] as Map, 'earnedCents': 0} : week['pay'] is Map ? week['pay'] as Map : const {};
  final type = pay['payType'] ?? (week['employee'] as Map?)?['payType'], rate = pay['rateCents'] ?? (week['employee'] as Map?)?['payRateCents'];
  final earned = pay['earnedCents'];
  if (pay['payrollEligible'] == false || pay['rateComplete'] == false || rate is! int || earned is! int) return null;
  var ahead = 0, planned = 0;
  for (final p in rows(week['plans'])) {
    if ('${p['date']}'.compareTo(today) < 0) continue;
    final m = planMinutes(p);
    if (m > 0) p['date'] == today ? planned += m : ahead += m;
  }
  // An open Mesai is not earned yet, so it stays part of the plan.
  for (final x in rows(week['work'])) {
    if (x['voided'] != true && x['open'] != true && x['end'] != null && x['date'] == today && x['minutes'] is int) planned -= x['minutes'] as int;
  }
  if (planned > 0) ahead += planned;
  if (type == 'Haftalık Sabit') return (cents: ahead > 0 && earned < rate ? rate : earned, minutes: ahead);
  return type == 'Saatlik' ? (cents: earned + (ahead * rate / 60).round(), minutes: ahead) : null;
}

/// The planned days of a week and their minutes.
({int days, int minutes}) plannedWork(Json week) {
  final days = <Object?>{};
  var minutes = 0;
  for (final p in rows(week['plans'])) {
    final m = planMinutes(p);
    if (m <= 0) continue;
    days.add(p['date']);
    minutes += m;
  }
  return (days: days.length, minutes: minutes);
}

/// Minutes of one plan; a day off or a cancelled plan has none.
int planMinutes(Json p) {
  if (p['dayOff'] == true || p['cancelled'] == true) return 0;
  int at(Object? hm) => switch ('$hm'.split(':')) { [final h, final m, ...] => (int.tryParse(h) ?? 0) * 60 + (int.tryParse(m) ?? 0), _ => 0 };
  final a = at(p['start']), b = at(p['end']), rest = p['breakMinutes'];
  return (b <= a ? b + 1440 : b) - a - (rest is int ? rest : 0);
}

/// Mondays from the week of last month's 1st up to this week.
List<String> myStatsWeeks(String today) {
  final (_, prevFirst, _) = statsMonths(today);
  final weeks = <String>[];
  for (var m = statsMonday(prevFirst); m.compareTo(today) <= 0; m = statsAddDays(m, 7)) {
    weeks.add(m);
  }
  return weeks;
}

/// Hours of the current month per calendar week: ("1–6", minutes, current?).
List<({String label, int minutes, bool now})> monthWeeks(List<WorkEntry> entries, String today) {
  final (first, _, _) = statsMonths(today);
  final next = statsAddDays(statsMonths(statsAddDays(first, 31)).$1, -1);
  final out = <({String label, int minutes, bool now})>[];
  for (var m = statsMonday(first); m.compareTo(next) <= 0; m = statsAddDays(m, 7)) {
    final from = m.compareTo(first) < 0 ? first : m, end = statsAddDays(m, 6);
    final to = end.compareTo(next) > 0 ? next : end;
    int d(String x) => int.parse(x.substring(8));
    out.add((label: from == to ? '${d(from)}' : '${d(from)}–${d(to)}', minutes: workTotals(entries, from, to).minutes,
      now: today.compareTo(from) >= 0 && today.compareTo(to) <= 0));
  }
  return out;
}

/// "7,5 sa" over a bar.
String shortHours(int minutes) {
  final tenths = (minutes / 6).round();
  return tenths % 10 == 0 ? '${tenths ~/ 10}' : '${tenths ~/ 10},${tenths % 10}';
}

class MyWorkStatsCard extends StatefulWidget {
  const MyWorkStatsCard({super.key, required this.api, required this.today, this.currentWeek, this.onOpen});
  final NohutApi api;
  final String today;
  final Json? currentWeek;
  final VoidCallback? onOpen;
  @override
  State<MyWorkStatsCard> createState() => _MyWorkStatsCardState();
}

class _MyWorkStatsCardState extends State<MyWorkStatsCard> {
  WorkStats? stats;
  List<WorkEntry> entries = const [];
  bool month = false;
  int? picked;
  bool showMoney = false;
  Json? week;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MyWorkStatsCard old) {
    super.didUpdateWidget(old);
    if (old.currentWeek != widget.currentWeek || old.today != widget.today) _load();
  }

  Future<void> _load() async {
    final weeks = myStatsWeeks(widget.today);
    try {
      final answers = await Future.wait([
        for (final ws in weeks)
          widget.api.work('GET', 'week', query: {'weekStart': ws}).then((r) =>
              r.$1 == 200 && r.$2['week'] is Map ? Map<String, dynamic>.from(r.$2['week'] as Map) : null,
            onError: (_) => null),
      ]);
      final got = answers.whereType<Json>().toList();
      if (!mounted || got.isEmpty) return;
      setState(() {
        entries = myWorkEntries(got);
        stats = workStats(entries, widget.today);
        showMoney = got.any((w) => w['pay'] is Map && (w['pay'] as Map)['payrollEligible'] != false);
        week = got.lastWhere((w) => w['weekStart'] == statsMonday(widget.today), orElse: () => got.last);
      });
    } catch (_) {/* the card stays hidden */}
  }

  @override
  Widget build(BuildContext context) {
    final s = stats;
    if (s == null) return const SizedBox.shrink();
    final nc = context.nohut;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final green = dark ? const Color(0xff3fae7c) : const Color(0xff1a7046);
    final gold = dark ? const Color(0xffc98f1f) : NohutStyle.gold;

    // One tile per period; the chosen one drives the graph below.
    Widget tile(String key, String title, bool isMonth, WorkTotals t, WorkTotals before) {
      final on = month == isMonth;
      final change = statsChange(t.minutes, before.minutes);
      return Expanded(child: Material(
        color: on ? green.withValues(alpha: dark ? .20 : .12) : nc.raised.withValues(alpha: .6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: on ? green : nc.outline, width: on ? 1.6 : 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(key: ValueKey('$key-tile'), onTap: () => setState(() { month = isMonth; picked = null; }),
          child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 12), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: nc.muted))),
                if (change != null) Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(change > 0 ? Icons.arrow_upward : change < 0 ? Icons.arrow_downward : Icons.remove, size: 14,
                      color: change < 0 ? nc.danger : nc.success),
                  Text('%${change.abs()}', key: ValueKey('$key-change'), style: TextStyle(fontSize: 12.5,
                      fontWeight: FontWeight.w800, color: change < 0 ? nc.danger : nc.success)),
                ]),
              ]),
              const SizedBox(height: 6),
              FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(
                WorkFormat.hours(t.minutes), key: ValueKey('$key-hours'),
                style: TextStyle(fontSize: 23, height: 1.1, fontWeight: FontWeight.w800, color: nc.heading))),
              if (showMoney) Padding(padding: const EdgeInsets.only(top: 3), child: FittedBox(
                fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(
                  t.cents == null ? 'Ücret —' : money(t.cents!), key: ValueKey('$key-money'),
                  style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: nc.success)))),
            ])))));
    }

    final plans = rows(week?['plans']).where((p) => p['dayOff'] != true && p['cancelled'] != true);
    int planMinutes(String day) => plans.where((p) => p['date'] == day).fold<int>(0, (a, p) {
      final st = '${p['start']}', en = '${p['end']}';
      int hm(String v) => int.tryParse(v.split(':').first) == null ? 0
          : int.parse(v.split(':')[0]) * 60 + int.parse(v.split(':')[1]);
      var m = hm(en) - hm(st);
      if (m <= 0 || p['endsNextDay'] == true) m += 1440;
      return a + m - (p['breakMinutes'] is int ? p['breakMinutes'] as int : 0);
    });
    const names = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];
    final bars = month
        ? [for (final w in monthWeeks(entries, widget.today)) (label: w.label, minutes: w.minutes, plan: 0, now: w.now)]
        : [for (var i = 0; i < 7; i++) (label: names[i], minutes: s.dailyMinutes[i],
            plan: planMinutes(statsAddDays(s.weekStart, i)), now: statsAddDays(s.weekStart, i) == widget.today)];
    final top = [for (final b in bars) ...[b.minutes, b.plan], 60].reduce((a, b) => a > b ? a : b);
    final anyPlan = bars.any((b) => b.plan > 0);
    const height = 96.0;

    Widget bar(int i) {
      final b = bars[i];
      return Expanded(child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => picked = picked == i ? null : i),
        child: Column(children: [
          SizedBox(height: 18, child: b.minutes == 0 ? null : FittedBox(child: Text(shortHours(b.minutes),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: nc.heading)))),
          const SizedBox(height: 3),
          SizedBox(height: height, child: Stack(alignment: Alignment.bottomCenter, children: [
            // The empty column keeps days without Mesai readable.
            Container(width: 24, decoration: BoxDecoration(color: nc.outline.withValues(alpha: picked == i ? .8 : .38),
                borderRadius: BorderRadius.circular(6))),
            if (b.minutes > 0) AnimatedContainer(key: ValueKey(month ? 'my-week-bar-$i' : 'my-day-bar-$i'),
              duration: const Duration(milliseconds: 250), width: 24, height: height * b.minutes / top,
              decoration: BoxDecoration(color: green, borderRadius: const BorderRadius.vertical(top: Radius.circular(4)))),
            if (b.plan > 0) Positioned(bottom: (height * b.plan / top - 3).clamp(0, height - 3), child: Container(
                width: 34, height: 3, decoration: BoxDecoration(color: gold, borderRadius: BorderRadius.circular(2)))),
          ])),
          const SizedBox(height: 6),
          Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: b.now ? BoxDecoration(color: gold.withValues(alpha: .28), borderRadius: BorderRadius.circular(99)) : null,
            child: FittedBox(child: Text(b.label, style: TextStyle(fontSize: 12.5,
                fontWeight: b.now ? FontWeight.w800 : FontWeight.w600, color: b.now ? nc.heading : nc.muted)))),
        ])));
    }

    final last = month ? s.lastMonth : s.lastWeek;
    final p = picked == null || picked! >= bars.length ? null : bars[picked!];
    return Card(
      key: const ValueKey('home-my-stats'),
      child: Padding(padding: const EdgeInsets.fromLTRB(14, 6, 14, 14), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(showMoney ? 'Saat ve Kazanç' : 'Çalışma Saatleri',
                style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 19, color: nc.heading))),
            IconButton(tooltip: 'Maaş & Avans', onPressed: widget.onOpen, icon: const Icon(Icons.chevron_right)),
          ]),
          Row(children: [
            tile('my-week', 'Bu hafta', false, s.week, s.lastWeekToDate),
            const SizedBox(width: 10),
            tile('my-month', 'Bu ay', true, s.month, s.lastMonthToDate),
          ]),
          const SizedBox(height: 14),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (var i = 0; i < bars.length; i++) bar(i)]),
          const SizedBox(height: 10),
          if (p != null)
            Text([p.label, 'Mesai ${WorkFormat.hours(p.minutes)}', if (p.plan > 0) 'Vardiya ${WorkFormat.hours(p.plan)}'].join(' · '),
                key: const ValueKey('my-picked'), textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: nc.heading))
          else if (anyPlan)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(width: 11, height: 11, decoration: BoxDecoration(color: green, borderRadius: BorderRadius.circular(3))),
              Text('  Mesai (saat)', style: TextStyle(fontSize: 12.5, color: nc.muted)), const SizedBox(width: 18),
              Container(width: 16, height: 3, color: gold),
              Text('  Vardiya', style: TextStyle(fontSize: 12.5, color: nc.muted)),
            ])
          else
            Text(month ? 'Haftalara göre saat' : 'Günlere göre saat', textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: nc.muted)),
          const Divider(height: 22),
          Row(children: [
            Text(month ? 'Geçen ay toplam' : 'Geçen hafta toplam', style: TextStyle(fontSize: 13, color: nc.muted)),
            const SizedBox(width: 8),
            Expanded(child: Text([WorkFormat.hours(last.minutes), if (showMoney && last.cents != null) money(last.cents!)].join(' · '),
                textAlign: TextAlign.end, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: nc.heading))),
          ]),
        ])),
    );
  }
}
