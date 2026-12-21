/// Owner 2026-12-21: on the Personel home, the signed-in employee's own hours
/// and pay this week and this month (from the 1st), the change against the
/// same days of last week / last month, last month's total and this week's
/// Vardiya vs Mesai as a small graph. Same calculation as the POS
/// (nohut_core work_stats). Only the session's own weeks are read.
library;

import 'package:flutter/material.dart';
import 'package:nohut_core/work_stats.dart';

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

/// Mondays from the week of last month's 1st up to this week.
List<String> myStatsWeeks(String today) {
  final (_, prevFirst, _) = statsMonths(today);
  final weeks = <String>[];
  for (var m = statsMonday(prevFirst); m.compareTo(today) <= 0; m = statsAddDays(m, 7)) {
    weeks.add(m);
  }
  return weeks;
}

const _plan = Color(0xff5B8DC9);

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
        stats = workStats(myWorkEntries(got), widget.today);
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
    Widget delta(int? a, int? b) {
      final label = statsChangeLabel(a, b);
      if (label == null) return const SizedBox(height: 14);
      final c = statsChange(a, b)!;
      return Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
        color: c > 0 ? nc.success : c < 0 ? nc.danger : nc.muted));
    }
    Widget block(String key, String title, WorkTotals t, WorkTotals before, String compare) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(fontFamily: 'Barlow', fontSize: 13, fontWeight: FontWeight.w700, color: nc.muted)),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(
          WorkFormat.hours(t.minutes), key: ValueKey('$key-hours'),
          style: TextStyle(fontFamily: 'Barlow', fontSize: 20, fontWeight: FontWeight.w800, color: nc.heading))),
        delta(t.minutes, before.minutes),
        if (showMoney) ...[
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(
            t.cents == null ? 'Ücret —' : money(t.cents!), key: ValueKey('$key-money'),
            style: TextStyle(fontFamily: 'Barlow', fontSize: 17, fontWeight: FontWeight.w700, color: nc.success))),
          delta(t.cents, before.cents),
        ],
        Text(compare, style: TextStyle(fontSize: 11, color: nc.muted)),
      ]));
    final plans = rows(week?['plans']).where((p) => p['dayOff'] != true && p['cancelled'] != true);
    int planMinutes(String day) => plans.where((p) => p['date'] == day).fold<int>(0, (a, p) {
      final st = '${p['start']}', en = '${p['end']}';
      int hm(String v) => int.tryParse(v.split(':').first) == null ? 0
          : int.parse(v.split(':')[0]) * 60 + int.parse(v.split(':')[1]);
      var m = hm(en) - hm(st);
      if (m <= 0 || p['endsNextDay'] == true) m += 1440;
      return a + m - (p['breakMinutes'] is int ? p['breakMinutes'] as int : 0);
    });
    final days = [for (var i = 0; i < 7; i++) statsAddDays(s.weekStart, i)];
    final plan = [for (final d in days) planMinutes(d)];
    final top = [...s.dailyMinutes, ...plan, 60].reduce((a, b) => a > b ? a : b);
    const names = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];
    return Card(
      key: const ValueKey('home-my-stats'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen,
        child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(showMoney ? 'Saat ve Kazanç' : 'Çalışma Saatleri', style: TextStyle(fontFamily: 'Barlow',
              fontSize: 16, fontWeight: FontWeight.w700, color: nc.heading)),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            block('my-week', 'Bu hafta', s.week, s.lastWeekToDate, 'geçen hafta: ${WorkFormat.hours(s.lastWeek.minutes)}'
                '${showMoney && s.lastWeek.cents != null ? ' · ${money(s.lastWeek.cents!)}' : ''}'),
            const SizedBox(width: 12),
            block('my-month', 'Bu ay', s.month, s.lastMonthToDate, 'geçen ay: ${WorkFormat.hours(s.lastMonth.minutes)}'
                '${showMoney && s.lastMonth.cents != null ? ' · ${money(s.lastMonth.cents!)}' : ''}'),
          ]),
          const SizedBox(height: 12),
          // This week: Vardiya (outline) vs Mesai (filled), per day.
          SizedBox(height: 86, child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < 7; i++) Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              SizedBox(height: 62, child: Stack(alignment: Alignment.bottomCenter, children: [
                if (plan[i] > 0) Container(width: 22, height: 62 * plan[i] / top,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: _plan, width: 1.5), color: _plan.withValues(alpha: .14))),
                if (s.dailyMinutes[i] > 0) Container(key: ValueKey('my-day-bar-$i'), width: 14,
                  height: 62 * s.dailyMinutes[i] / top,
                  decoration: BoxDecoration(color: nc.success, borderRadius: BorderRadius.circular(4))),
              ])),
              const SizedBox(height: 4),
              Text(names[i], style: TextStyle(fontSize: 11, fontWeight: days[i] == widget.today
                  ? FontWeight.w800 : FontWeight.w500, color: days[i] == widget.today ? nc.heading : nc.muted)),
            ])),
          ])),
          const SizedBox(height: 4),
          Text('Çerçeve: Vardiya · dolu: Mesai. Yüzde: geçen haftanın / ayın aynı günlerine göre.',
            style: TextStyle(fontSize: 11, color: nc.muted)),
        ])),
      ),
    );
  }
}

