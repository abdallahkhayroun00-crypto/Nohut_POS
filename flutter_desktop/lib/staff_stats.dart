/// Owner 2026-12-21: Genel Bakış "Personel Özeti": each person's hours and
/// pay this week and this month (from the 1st), with the change against the
/// same days of last week / last month, and last month's total. Uses the
/// POS payroll rules (rate in force per day, fixed weeks once, owner only
/// with payroll on) through nohut_core's shared calculation, so the PWA and
/// the APK show the same figures.
library;

import 'package:flutter/material.dart';
import 'package:nohut_core/work_stats.dart';

import 'brand.dart';
import 'payroll.dart';
import 'pos_logic.dart';
import 'workforce.dart';

/// One person's Mesai as shared entries. An open Mesai counts until [now].
List<WorkEntry> employeeWorkEntries(Json state, Map employee, DateTime now) {
  final id = employee['id'];
  final paid = isPayrollEligible(employee);
  final out = <WorkEntry>[];
  final fixedWeeks = <String>{};
  final rows = asMaps(state['shifts']).where((w) => w['employeeId'] == id && w['voided'] != true).toList()
    ..sort((a, b) => '${a['start']}'.compareTo('${b['start']}'));
  for (final w in rows) {
    final start = DateTime.tryParse('${w['start']}');
    if (start == null) continue;
    final day = istanbulDayOfInstant(start);
    final brk = w['breakMinutes'] is int ? w['breakMinutes'] as int : 0;
    final minutes = w['end'] == null
        ? (now.difference(start).inMinutes - brk).clamp(0, 24 * 60)
        : workMinutes(w);
    if (!paid) {
      out.add(WorkEntry(day, minutes, null));
      continue;
    }
    final monday = weekStartOf(day);
    final weekRate = payRateOn(employee, monday);
    if (weekRate?.$1 == 'Haftalık Sabit') {
      out.add(WorkEntry(day, minutes, 0));
      if (minutes > 0 && fixedWeeks.add(monday)) out.add(WorkEntry.fixed(day, weekRate!.$2));
      continue;
    }
    final rate = payRateOn(employee, day);
    out.add(WorkEntry.hourly(day, minutes, rate?.$1 == 'Saatlik' ? rate!.$2 : null));
  }
  return out;
}

String _hours(int m) => '${m ~/ 60} sa ${(m % 60).toString().padLeft(2, '0')} dk';

class StaffStatsPanel extends StatelessWidget {
  const StaffStatsPanel({super.key, required this.state, required this.businessDay, this.now});
  final Json state;
  final String businessDay;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final clock = (now ?? DateTime.now()).toUtc();
    final people = <(Map, WorkStats)>[];
    for (final e in asMaps(state['employees']).where((e) => e['active'] == true)) {
      final s = workStats(employeeWorkEntries(state, e, clock), businessDay);
      if (s.month.minutes + s.lastMonth.minutes + s.lastWeek.minutes == 0) continue;
      people.add((e, s));
    }
    Widget change(int? a, int? b) {
      final label = statsChangeLabel(a, b);
      if (label == null) return const SizedBox.shrink();
      final c = statsChange(a, b)!;
      return Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
        color: c > 0 ? NohutBrand.green : c < 0 ? const Color(0xffB54737) : NohutBrand.muted));
    }
    Widget cell(String key, WorkTotals t, {WorkTotals? before, String? note}) => Padding(
      padding: const EdgeInsets.all(6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_hours(t.minutes), key: ValueKey('$key-hours'),
          style: const TextStyle(fontWeight: FontWeight.w800)),
        if (before != null) change(t.minutes, before.minutes),
        Text(t.cents == null ? 'Ücret —' : formatTry(t.cents!), key: ValueKey('$key-money'),
          style: const TextStyle(fontWeight: FontWeight.w700, color: NohutBrand.green)),
        if (before != null) change(t.cents, before.cents),
        if (note != null) Text(note, style: const TextStyle(fontSize: 11, color: NohutBrand.muted)),
      ]));
    const head = TextStyle(fontWeight: FontWeight.w800, fontSize: 12);
    return Container(
      key: const ValueKey('overview-staff-stats'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xffE1E7E3))),
      child: people.isEmpty
        ? const Text('Bu ay Mesai kaydı yok.', style: TextStyle(color: NohutBrand.muted))
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: Table(
            defaultColumnWidth: const FixedColumnWidth(150),
            columnWidths: const {0: FixedColumnWidth(170)},
            children: [
              const TableRow(children: [
                Padding(padding: EdgeInsets.all(6), child: Text('Personel', style: head)),
                Padding(padding: EdgeInsets.all(6), child: Text('Bu hafta', style: head)),
                Padding(padding: EdgeInsets.all(6), child: Text('Geçen hafta', style: head)),
                Padding(padding: EdgeInsets.all(6), child: Text('Bu ay (1\'inden)', style: head)),
                Padding(padding: EdgeInsets.all(6), child: Text('Geçen ay', style: head)),
              ]),
              for (final (e, s) in people) TableRow(
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xffE1E7E3)))),
                children: [
                  Padding(padding: const EdgeInsets.all(6), child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${e['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text('${s.week.days} gün bu hafta · ${s.month.days} gün bu ay',
                        style: const TextStyle(fontSize: 11, color: NohutBrand.muted)),
                    ])),
                  cell('stats-week-${e['id']}', s.week, before: s.lastWeekToDate),
                  cell('stats-lastweek-${e['id']}', s.lastWeek),
                  cell('stats-month-${e['id']}', s.month, before: s.lastMonthToDate),
                  cell('stats-lastmonth-${e['id']}', s.lastMonth),
                ]),
            ])),
          const SizedBox(height: 6),
          const Text('▲▼: geçen haftanın / geçen ayın aynı günlerine göre. Açık Mesai şu ana kadar sayılır. '
              'Ücret, Maaş ile aynı kurallarla (o günkü ücret) hesaplanır.',
            style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
        ]),
    );
  }
}
