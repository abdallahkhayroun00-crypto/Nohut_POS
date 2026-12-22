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
import 'staff_profiles.dart';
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
    Widget change(int? a, int? b, {bool light = false}) {
      final label = statsChangeLabel(a, b);
      if (label == null) return const SizedBox.shrink();
      final c = statsChange(a, b)!;
      final color = c > 0 ? const Color(0xff1F7A52) : c < 0 ? const Color(0xffB54737) : NohutBrand.muted;
      return Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(color: color.withValues(alpha: light ? .25 : .1),
          borderRadius: BorderRadius.circular(20)),
        child: Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
          color: light ? Colors.white : color)));
    }
    Widget tile(String key, String title, WorkTotals t, {WorkTotals? before, bool hero = false}) {
      final fg = hero ? Colors.white : NohutBrand.ink;
      return Container(
        width: 168,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          gradient: hero ? const LinearGradient(colors: [NohutBrand.green, Color(0xff1E5A43)],
            begin: Alignment.topLeft, end: Alignment.bottomRight) : null,
          color: hero ? null : NohutBrand.cream,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: hero ? NohutBrand.gold.withValues(alpha: .6) : const Color(0xffE7E0CC))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
            color: hero ? const Color(0xffD9CBA8) : NohutBrand.muted)),
          const SizedBox(height: 4),
          Row(children: [
            Flexible(child: Text(_hours(t.minutes), key: ValueKey('$key-hours'),
              style: TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 16, color: fg))),
            if (before != null) change(t.minutes, before.minutes, light: hero),
          ]),
          const SizedBox(height: 2),
          Row(children: [
            Flexible(child: Text(t.cents == null ? 'Ücret —' : formatTry(t.cents!), key: ValueKey('$key-money'),
              style: TextStyle(fontWeight: FontWeight.w800,
                color: hero ? NohutBrand.gold : NohutBrand.green))),
            if (before != null) change(t.cents, before.cents, light: hero),
          ]),
          Text('${t.days} gün', style: TextStyle(fontSize: 10,
            color: hero ? const Color(0xffD9CBA8) : NohutBrand.muted)),
        ]));
    }
    Widget week(WorkStats s) {
      const names = ['P', 'S', 'Ç', 'P', 'C', 'C', 'P'];
      final top = s.dailyMinutes.fold<int>(60, (a, b) => b > a ? b : a);
      return SizedBox(width: 120, height: 62, child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 7; i++) Expanded(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              Tooltip(message: _hours(i < s.dailyMinutes.length ? s.dailyMinutes[i] : 0),
                child: Container(
                  height: 4 + 40 * ((i < s.dailyMinutes.length ? s.dailyMinutes[i] : 0) / top),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(3),
                    gradient: const LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter,
                      colors: [NohutBrand.green, Color(0xff3E8E6C)])))),
              const SizedBox(height: 3),
              Text(names[i], style: const TextStyle(fontSize: 9, color: NohutBrand.muted, fontWeight: FontWeight.w700)),
            ]))),
        ]));
    }
    return Container(
      key: const ValueKey('overview-staff-stats'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xffE1E7E3)),
        boxShadow: const [BoxShadow(color: Color(0x14123B2D), blurRadius: 18, offset: Offset(0, 6))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xffEEE7D3))),
            color: Color(0xffFBF8F0)),
          child: Row(children: [
            Container(padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(color: NohutBrand.green, borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.payments_rounded, color: NohutBrand.gold, size: 18)),
            const SizedBox(width: 10),
            const Expanded(child: Text('Saat ve Kazanç', style: TextStyle(
              fontFamily: NohutBrand.headingFont, fontSize: 17, color: NohutBrand.green))),
            const Text('Maaş kurallarıyla', style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
          ])),
        Padding(
          padding: const EdgeInsets.all(12),
          child: people.isEmpty
            ? const Text('Bu ay Mesai kaydı yok.', style: TextStyle(color: NohutBrand.muted))
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (e, s) in people) Container(
                key: ValueKey('stats-person-${e['id']}'),
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xffEEF1EC))),
                child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  SizedBox(width: 190, child: Row(children: [
                    nohutAvatar(Json.from(e), size: 40),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${e['name']}', maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, color: NohutBrand.ink)),
                      Text('${s.week.days} gün bu hafta · ${s.month.days} gün bu ay',
                        style: const TextStyle(fontSize: 11, color: NohutBrand.muted)),
                    ])),
                  ])),
                  tile('stats-week-${e['id']}', 'Bu hafta', s.week, before: s.lastWeekToDate, hero: true),
                  tile('stats-lastweek-${e['id']}', 'Geçen hafta', s.lastWeek),
                  tile('stats-month-${e['id']}', 'Bu ay (1\'inden)', s.month, before: s.lastMonthToDate),
                  tile('stats-lastmonth-${e['id']}', 'Geçen ay', s.lastMonth),
                  week(s),
                ])),
              const Text('▲▼: geçen haftanın / geçen ayın aynı günlerine göre. Açık Mesai şu ana kadar sayılır. '
                  'Ücret, Maaş ile aynı kurallarla (o günkü ücret) hesaplanır. Grafik: bu haftanın günleri.',
                style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
            ]),
        ),
      ]),
    );
  }
}

/// Nohut brand accents for people (avatar ring only; bars keep the two
/// meaning colours: gold Vardiya, green Mesai).
const _personAccents = [
  Color(0xff1F6B4F), Color(0xffC7A15D), Color(0xff2E7D8C), Color(0xffA65A3A),
  Color(0xff6B5BA8), Color(0xff4D7C6D),
];

/// The face for a name on an order or a wage line (those keep the name, not
/// the id): photo, else the initials; nothing when nobody is assigned.
class StaffFace extends StatelessWidget {
  const StaffFace(this.name, {super.key, this.size = 22, this.gap = 7});
  final String name;
  final double size, gap;
  @override
  Widget build(BuildContext context) {
    final n = name.trim();
    if (n.isEmpty || n == 'Atanmamış' || n == '—' || n == 'Kasa (PC)') return const SizedBox.shrink();
    return ValueListenableBuilder(valueListenable: staffProfiles, builder: (context, all, _) {
      final same = [for (final p in all.entries) if ('${p.value['name'] ?? ''}'.trim() == n) p.key];
      return Padding(padding: EdgeInsets.only(right: gap),
        // Two people with one name: initials, never the wrong face.
        child: nohutAvatar({'id': same.length == 1 ? same.single : null, 'name': n}, size: size));
    });
  }
}

Widget nohutAvatar(Json e, {double size = 34}) {
  final name = '${e['name'] ?? '?'}'.trim();
  final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  final initials = parts.isEmpty ? '?' : parts.length == 1
      ? parts.first.substring(0, 1)
      : '${parts.first[0]}${parts.last[0]}';
  final id = e['id'] is int ? e['id'] as int : name.hashCode;
  final c = _personAccents[id.abs() % _personAccents.length];
  return StaffPhotoCircle(employeeId: e['id'], size: size, fallback: Container(
    width: size, height: size, alignment: Alignment.center,
    decoration: BoxDecoration(shape: BoxShape.circle,
      gradient: LinearGradient(colors: [c, Color.lerp(c, Colors.black, .25)!],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
      border: Border.all(color: NohutBrand.gold, width: 1.5)),
    child: Text(initials.toUpperCase(), style: TextStyle(color: Colors.white,
      fontFamily: NohutBrand.headingFont, fontSize: size * .38))));
}

