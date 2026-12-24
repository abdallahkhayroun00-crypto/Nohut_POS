/// Mesai ve maaş fişi (owner 2026-12-22): each person's days, from–to hours,
/// worked time and wage on a receipt. Printed by itself when the POS first
/// runs on Monday (the week that just ended), and at any time from Personel
/// with a period, people and what to show.
///
/// Nothing new is calculated for a whole week: the numbers come from
/// payroll.dart, so the slip, Maaşlar and the phones always agree.
library;

import 'package:flutter/material.dart';

import 'ledger_ui.dart';
import 'operations_ui.dart' show EditState;
import 'payroll.dart';
import 'pos_logic.dart';
import 'receipt_layout.dart' show staffSlipTitle, staffTeamSlipTitle;
import 'receipt_preview.dart';
import 'staff_profiles.dart' show staffClaims;
import 'workforce.dart';

const _days = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];

String _dm(String day) => '${day.substring(8, 10)}.${day.substring(5, 7)}';
String _dmy(String day) => '${_dm(day)}.${day.substring(0, 4)}';
String _wd(String day) => _days[DateTime.parse(day).weekday - 1];
String _hours(int minutes) => minutes < 60 ? '$minutes dk'
    : '${minutes ~/ 60} sa${minutes % 60 == 0 ? '' : ' ${minutes % 60} dk'}';

/// `settings.staffSlip`: what a slip shows and the Monday printing.
class StaffSlipSettings {
  const StaffSlipSettings({this.auto = true, this.from = '08:00', this.pay = true,
    this.days = true, this.sign = false, this.team = true, this.lastWeek, this.error});
  /// Print last week's slips when the POS first runs on Monday, from [from] on.
  final bool auto;
  final String from;
  final bool pay, days, sign, team;
  /// Monday of the last week printed automatically.
  final String? lastWeek;
  /// Why the last automatic printing did not finish.
  final String? error;

  static StaffSlipSettings of(Json state) {
    final settings = state['settings'], raw = settings is Map ? settings['staffSlip'] : null;
    if (raw is! Map) return const StaffSlipSettings();
    return StaffSlipSettings(
      auto: raw['auto'] != false, pay: raw['pay'] != false, days: raw['days'] != false,
      sign: raw['sign'] == true, team: raw['team'] != false,
      from: RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch('${raw['from']}') ? '${raw['from']}' : '08:00',
      lastWeek: isCalendarDay(raw['lastWeek']) ? '${raw['lastWeek']}' : null,
      error: raw['error'] is String ? raw['error'] as String : null);
  }
}

void saveStaffSlipSettings(Json state, Map<String, Object?> change) {
  final settings = state['settings'] is Map ? state['settings'] as Map : (state['settings'] = <String, dynamic>{}) as Map;
  final old = settings['staffSlip'];
  settings['staffSlip'] = <String, dynamic>{if (old is Map) ...old.cast<String, dynamic>(), ...change};
}

/// The week (its Monday) to print by itself now, or null. A Monday the POS
/// stayed closed is caught up on the next day it runs. Before the first
/// automatic slip only a Monday counts, so a new Setup prints nothing old.
String? dueStaffSlipWeek(Json state, DateTime now) {
  final cfg = StaffSlipSettings.of(state);
  if (!cfg.auto) return null;
  final today = istanbulDayOfInstant(now), monday = weekStartOf(today), week = addDays(monday, -7);
  if (cfg.lastWeek == null ? today != monday : cfg.lastWeek!.compareTo(week) >= 0) return null;
  return hmOf(now).compareTo(cfg.from) < 0 ? null : week;
}

/// One person's work between two days (both included).
class StaffSlipData {
  StaffSlipData._(this.employee, this.work, this.minutes, this.days, this.open, this.earnedCents,
      this.payNote, this.rates, this.payments, this.paidCents, this.remainingCents, this.sent, this.weeks);
  final Json employee;
  final List<Json> work;
  final int minutes, days;
  /// A Mesai without Bitiş: shown, not counted.
  final bool open;
  final int? earnedCents;
  /// Why there is no wage.
  final String? payNote;
  final List<(String, int)> rates;
  final List<Json> payments;
  final int paidCents;
  /// Only for whole weeks, because payments belong to a week.
  final int? remainingCents;
  /// payrollStatus of every whole week with work or money, oldest first.
  final List<Json> weeks;
  /// "Gönderildi" etc. when the period is one week.
  final String? sent;
  bool get empty => work.isEmpty && payments.isEmpty;

  factory StaffSlipData.of(Json state, int employeeId, String from, String to, {required String today}) {
    final e = asMaps(state['employees']).firstWhere((e) => e['id'] == employeeId);
    bool inside(String day) => day.compareTo(from) >= 0 && day.compareTo(to) <= 0;
    String dayOfWork(Json w) => istanbulDayOfInstant(DateTime.parse('${w['start']}'));
    final work = [for (final w in asMaps(state['shifts']))
      if (w['employeeId'] == employeeId && w['voided'] != true && inside(dayOfWork(w))) w]
      ..sort((a, b) => '${a['start']}'.compareTo('${b['start']}'));
    final done = [for (final w in work) if (w['end'] != null) w];
    final whole = weekStartOf(from) == from && addDays(weekStartOf(to), 6) == to;
    int? earned = 0, remaining = whole ? 0 : null;
    var paid = 0;
    String? note;
    final rates = <(String, int)>{};
    final payments = <Json>[], weeks = <Json>[];
    for (final w in done) {
      if (payRateOn(e, dayOfWork(w)) case final r?) rates.add(r);
    }
    for (var week = weekStartOf(from); week.compareTo(to) <= 0; week = addDays(week, 7)) {
      if (from.compareTo(week) <= 0 && to.compareTo(addDays(week, 6)) >= 0) {
        final st = payrollStatus(state, employeeId, week, today: today);
        final cents = st['earnedCents'] as int?;
        if (cents == null) note = 'Ücret belirlenmedi';
        earned = earned == null || cents == null ? null : earned + cents;
        if (whole) {
          if (st['financialStatus'] != 'Çalışma kaydı yok') weeks.add(st);
          paid += st['paidCents'] as int? ?? 0;
          final left = st['remainingCents'] as int?;
          remaining = remaining == null || left == null ? null : remaining + left;
          payments.addAll(payrollPaymentsFor(state, employeeId, week));
        }
        continue;
      }
      // Part of a week: only hours can be priced.
      final part = [for (final w in done) if (weekStartOf(dayOfWork(w)) == week) w];
      var sum = 0;
      for (final w in part) {
        final rate = payRateOn(e, dayOfWork(w));
        if (rate == null) {
          note = 'Ücret belirlenmedi';
        } else if (rate.$1 != 'Saatlik') {
          note = 'Haftalık sabit ücret yalnız tam haftada hesaplanır';
        } else {
          sum += rate.$2 * workMinutes(w);
        }
      }
      earned = earned == null || note != null ? null : earned + (sum + 30) ~/ 60;
    }
    if (!whole) {
      payments.addAll([for (final p in asMaps((state['finance'] as Map?)?['payrollPayments']))
        if (p['employeeId'] == employeeId && inside('${p['paidOn']}')) p]);
      paid = payments.fold(0, (n, p) => n + (p['amountCents'] as int));
    }
    // A corrected payment and its correction cancel out: leave both off paper.
    final here = {for (final p in payments) p['id']};
    final undone = {for (final p in payments) if (here.contains(p['reverses'])) p['reverses']};
    payments.removeWhere((p) => undone.contains(p['id']) || undone.contains(p['reverses']));
    return StaffSlipData._(e, work, done.fold(0, (n, w) => n + workMinutes(w)),
      {for (final w in work) dayOfWork(w)}.length, done.length != work.length, earned, note,
      rates.toList(), payments, paid, remaining,
      whole && addDays(from, 6) == to ? '${weekStatus(state, employeeId, from)['status']}' : null, weeks);
  }
}

/// Purchases for the shop still to be paid back, by the day they were made.
List<Json> _claimsOf(List<Json>? claims, int employeeId, String from, String to) => [
  for (final c in claims ?? staffClaims.value)
    if (c['employeeId'] == employeeId && '${c['date']}'.compareTo(from) >= 0 && '${c['date']}'.compareTo(to) <= 0) c
]..sort((a, b) => '${a['date']}'.compareTo('${b['date']}'));

int _claimCents(List<Json> claims) => claims.fold(0, (n, c) => n + (c['amountCents'] as int));

/// One printed line: tabs and line breaks from a phone would break the columns.
String _claimText(Json c) => [c['what'], c['place']].whereType<String>()
    .map((t) => t.replaceAll(RegExp(r'\s+'), ' ').trim()).where((t) => t.isNotEmpty).join(' · ');

String _period(String from, String to) => from == to ? '${_wd(from)} ${_dmy(from)}'
    : '${_wd(from)} ${_dmy(from)} – ${_wd(to)} ${_dmy(to)}';

/// "07.12 – 20.12.2026".
String _shortPeriod(String from, String to) => from == to ? _dmy(from)
    : from.substring(0, 4) == to.substring(0, 4) ? '${_dm(from)} – ${_dmy(to)}' : '${_dmy(from)} – ${_dmy(to)}';

const _months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];

/// "07 – 13 Aralık", "30 Kasım – 06 Aralık".
String _weekName(String from, String to) {
  String month(String day) => _months[int.parse(day.substring(5, 7)) - 1];
  final a = from.substring(8, 10), b = '${to.substring(8, 10)} ${month(to)}';
  return from == to ? b : from.substring(0, 7) == to.substring(0, 7) ? '$a – $b' : '$a ${month(from)} – $b';
}

/// Whole amounts without ",00", for the tiles.
String _round(int cents) => formatTry(cents).replaceFirst(',00', '');

const _states = {'Kısmen Ödendi': 'Kısmen'};

/// The lines of one slip; how they are drawn is in staff_slip_art.dart.
String staffSlipText(Json state, int employeeId, String from, String to,
    {required DateTime now, bool days = true, bool pay = true, bool sign = false, List<Json>? claims}) {
  final d = StaffSlipData.of(state, employeeId, from, to, today: istanbulDayOfInstant(now));
  final bought = pay ? _claimsOf(claims, employeeId, from, to) : const <Json>[];
  final lines = ['NOHUT FALAFEL · $staffSlipTitle', '@${d.employee['name']}',
    pay ? '~Mesai ve Maaş Fişi' : '~Mesai Fişi', '~*${_shortPeriod(from, to)}'];
  // Kalan exists only for whole weeks, because payments belong to a week.
  if (pay && d.remainingCents != null) {
    lines.add('=ALACAĞI\t${formatTry(d.remainingCents! + _claimCents(bought))}');
  } else if (pay && d.earnedCents != null) {
    lines.add('=MAAŞ\t${formatTry(d.earnedCents!)}');
  } else {
    lines.add('=TOPLAM SÜRE\t${_hours(d.minutes)}');
  }
  if (pay) {
    final kinds = {for (final p in d.payments) p['kind'] == 'Avans' ? 'avans' : 'ödeme'}.toList()..sort();
    final rate = d.rates.length == 1 ? d.rates.single : null;
    lines
      ..add('[]Çalışma\t${_hours(d.minutes)}\t${d.days} gün')
      ..add('[]Maaş\t${d.earnedCents == null ? '–' : _round(d.earnedCents!)}\t'
          '${d.rates.isEmpty ? (d.payNote == null ? ' ' : 'ücret yok') : rate == null ? 'ücret değişti'
            : rate.$1 == 'Saatlik' ? 'saati ${_round(rate.$2)}' : 'haftası ${_round(rate.$2)}'}')
      ..add('[]Alınan\t${_round(d.paidCents)}\t${kinds.isEmpty ? 'ödeme yok' : kinds.join(' + ')}')
      ..add('[]Dükkan için\t${_round(_claimCents(bought))}\t${bought.isEmpty ? 'alışveriş yok' : '${bought.length} alışveriş'}');
    if (d.earnedCents == null) lines.add('Maaş hesaplanamadı: ${d.payNote}');
  }
  if (d.work.isEmpty) lines.add('Bu dönemde mesai kaydı yok');
  for (var week = weekStartOf(from); week.compareTo(to) <= 0; week = addDays(week, 7)) {
    final sunday = addDays(week, 6), money = pay ? d.weeks.where((w) => w['weekStart'] == week).firstOrNull : null;
    final byDay = <String, List<Json>>{};
    for (final w in d.work) {
      final day = istanbulDayOfInstant(DateTime.parse('${w['start']}'));
      if (weekStartOf(day) == week) (byDay[day] ??= []).add(w);
    }
    if (byDay.isEmpty && money == null || !days && money == null) continue;
    int minutes(List<Json> of) => of.fold(0, (n, w) => n + (w['end'] == null ? 0 : workMinutes(w)));
    final total = _hours(byDay.values.fold(0, (n, l) => n + minutes(l))), status = money?['financialStatus'];
    lines.add('##${_weekName(week.compareTo(from) < 0 ? from : week, sunday.compareTo(to) > 0 ? to : sunday)}\t'
        '${status == null ? '' : '${_states[status] ?? status} · '}$total');
    if (days && byDay.isNotEmpty) {
      for (var i = 0; i < 7; i++) {
        final work = byDay[addDays(week, i)] ?? const <Json>[];
        lines.add(['||${_days[i]}', '${minutes(work)}', for (final w in work)
          '${hmOf(DateTime.parse('${w['start']}'))}–${w['end'] == null ? '?' : hmOf(DateTime.parse('${w['end']}'))}'].join('\t'));
      }
    }
    if (money != null) {
      // Owner 2026-12-23: for every week, was it paid in full, partly or not.
      final earned = money['earnedCents'] as int?, left = money['remainingCents'] as int?, over = money['overpaidCents'] as int? ?? 0;
      lines.add('Maaş ${earned == null ? '–' : formatTry(earned)}\t*${over > 0 ? 'Fazla ${formatTry(over)}'
          : 'Kalan ${left == null ? '–' : formatTry(left)}'}');
    }
  }
  if (d.open) lines.add('Bitişi yazılmayan mesai toplama dahil değildir.');
  if (pay && d.payments.isNotEmpty) {
    lines.add('##Aldıkları');
    for (final p in [...d.payments]..sort((a, b) => '${a['paidOn']}'.compareTo('${b['paidOn']}'))) {
      lines.add('${_dm('${p['paidOn']}')} ${p['kind']} · ${p['method'] == 'Havale/EFT' ? 'IBAN' : p['method']}\t'
          '${formatTry(p['amountCents'] as int)}');
    }
  }
  // Owner 2026-12-23: money the person spent for the shop, next to the wage.
  if (bought.isNotEmpty) {
    lines.add('##Dükkan için aldıkları');
    for (final c in bought) {
      lines.add('${_dm('${c['date']}')} ${_claimText(c)}\t${formatTry(c['amountCents'] as int)}');
    }
  }
  if (sign) lines.add('İmza: ______________________');
  return (lines..add('^Yazdırma: ${_dmy(istanbulDayOfInstant(now))} ${hmOf(now)}')).join('\n');
}

String staffTeamSlipText(Json state, List<int> ids, String from, String to, {required DateTime now, bool pay = true, List<Json>? claims}) {
  final people = <String>[];
  var minutes = 0, earned = 0, left = 0, bought = 0, paid = 0, known = true, whole = true;
  for (final id in ids) {
    final d = StaffSlipData.of(state, id, from, to, today: istanbulDayOfInstant(now));
    minutes += d.minutes;
    people.add('##${d.employee['name']}\t${_hours(d.minutes)}');
    if (!pay) continue;
    if (d.earnedCents == null) { known = false; } else { earned += d.earnedCents!; }
    if (d.remainingCents == null) { whole = false; } else { left += d.remainingCents!; }
    paid += d.paidCents;
    people.add('Maaş ${d.earnedCents != null ? formatTry(d.earnedCents!)
        : d.payNote == 'Ücret belirlenmedi' ? 'ücret yok' : 'tam hafta seçin'}\t'
        '${d.remainingCents == null ? ' ' : '*Kalan ${formatTry(d.remainingCents!)}'}');
    if (d.paidCents != 0) people.add('Alınan\t${formatTry(d.paidCents)}');
    final spent = _claimCents(_claimsOf(claims, id, from, to));
    bought += spent;
    if (spent > 0) people.add('Dükkan için\t${formatTry(spent)}');
  }
  return ['NOHUT FALAFEL · $staffTeamSlipTitle', '@Ekip Özeti', '~${ids.length} kişi', '~*${_shortPeriod(from, to)}',
    if (!pay) '=TOPLAM SÜRE\t${_hours(minutes)}'
    else if (whole) '=KALAN\t${formatTry(left + bought)}'
    else '=TOPLAM MAAŞ\t${formatTry(earned)}',
    if (pay) ...[
      '[]Çalışma\t${_hours(minutes)}\t${ids.length} kişi',
      '[]Maaş\t${_round(earned)}\t${known ? 'toplam' : 'eksik'}',
      '[]Alınan\t${_round(paid)}\tavans ve ödeme',
      '[]Dükkan için\t${_round(bought)}\t${bought == 0 ? 'alışveriş yok' : 'alacaklar'}',
    ],
    ...people,
    '^Yazdırma: ${_dmy(istanbulDayOfInstant(now))} ${hmOf(now)}'].join('\n');
}

/// People with something to print in the period: payroll staff with work or a
/// payment, also someone who left meanwhile.
List<int> staffSlipPeople(Json state, String from, String to, {required DateTime now}) => [
  for (final e in asMaps(state['employees']))
    if (isPayrollEligible(e) && !StaffSlipData.of(state, e['id'] as int, from, to, today: istanbulDayOfInstant(now)).empty)
      e['id'] as int];

/// Everything the Monday printing sends, one text per slip.
List<String> staffSlipsForWeek(Json state, String week, {required DateTime now}) {
  final cfg = StaffSlipSettings.of(state), to = addDays(week, 6), ids = staffSlipPeople(state, week, to, now: now);
  return [
    for (final id in ids) staffSlipText(state, id, week, to, now: now, days: cfg.days, pay: cfg.pay, sign: cfg.sign),
    if (cfg.team && ids.length > 1) staffTeamSlipText(state, ids, week, to, now: now, pay: cfg.pay),
  ];
}

/// The automatic run. The week is marked before anything prints: after a crash
/// or a paper jam nothing comes out twice; the button prints it again.
/// Returns what to tell the person at the POS, or null when nothing was due.
Future<(String, bool)?> printDueStaffSlips({required Json Function() read, required EditState edit,
    required Future<void> Function(String text) print, required DateTime now}) async {
  final state = read(), week = dueStaffSlipWeek(state, now);
  if (week == null) return null;
  if ('${(state['settings'] as Map?)?['printerName'] ?? ''}'.trim().isEmpty) return null;
  final slips = staffSlipsForWeek(state, week, now: now);
  if (!edit((s) => saveStaffSlipSettings(s, {'lastWeek': week, 'error': null}))) return null;
  if (slips.isEmpty) return null;
  for (var i = 0; i < slips.length; i++) {
    try {
      await print(slips[i]);
    } catch (e) {
      final why = '${_period(week, addDays(week, 6))}: ${slips.length} fişten $i tanesi yazdırıldı. '
          '${'$e'.replaceFirst('FormatException: ', '')}';
      edit((s) => saveStaffSlipSettings(s, {'error': why}));
      return ('Personel fişleri yazdırılamadı. Personel › Saat ve Maaş Fişi’nden tekrar yazdırın.', true);
    }
  }
  return ('Geçen haftanın ${slips.length} personel fişi yazıcıya gönderildi.', false);
}

const _periods = ['Geçen hafta', 'Bu hafta', 'Bu ay', 'Geçen ay', 'Tarih seç'];

class StaffSlipDialog extends StatefulWidget {
  const StaffSlipDialog({super.key, required this.read, required this.edit, required this.print,
    this.person, this.week, this.now});
  final Json Function() read;
  final EditState edit;
  final Future<void> Function(String text) print;
  /// Opened from one person's page, at the week shown there.
  final int? person;
  final String? week;
  final DateTime? now;
  @override
  State<StaffSlipDialog> createState() => _StaffSlipDialogState();
}

class _StaffSlipDialogState extends State<StaffSlipDialog> {
  late final DateTime now = (widget.now ?? DateTime.now()).toUtc();
  late final String today = istanbulDayOfInstant(now);
  late String period, from, to;
  /// Null: everyone who has something in the period.
  late Set<int>? people = widget.person == null ? null : {widget.person!};
  late bool days, pay, sign, team;
  int shown = 0;
  bool busy = false;
  String? message;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    final cfg = StaffSlipSettings.of(widget.read()), monday = weekStartOf(today);
    days = cfg.days; pay = cfg.pay; sign = cfg.sign; team = cfg.team;
    from = widget.week ?? addDays(monday, -7);
    to = addDays(from, 6);
    staffClaims.addListener(_claimsChanged);
    period = from == monday ? 'Bu hafta' : from == addDays(monday, -7) ? 'Geçen hafta' : 'Tarih seç';
  }

  void _claimsChanged() { if (mounted) setState(() {}); }

  @override
  void dispose() {
    staffClaims.removeListener(_claimsChanged);
    super.dispose();
  }

  Future<void> _pick(String p) async {
    final monday = weekStartOf(today), first = DateTime.parse('${today.substring(0, 7)}-01');
    var (a, b) = switch (p) {
      'Bu hafta' => (monday, addDays(monday, 6)),
      'Geçen hafta' => (addDays(monday, -7), addDays(monday, -1)),
      'Bu ay' => (dayOf(first), today),
      'Geçen ay' => (dayOf(DateTime(first.year, first.month - 1)), addDays(dayOf(first), -1)),
      _ => (from, to),
    };
    if (p == 'Tarih seç') {
      final last = DateTime.parse(today), end = DateTime.parse(to), start = DateTime.parse(from);
      final r = await showDateRangePicker(context: context, firstDate: DateTime(2020), lastDate: last,
        initialDateRange: DateTimeRange(start: start.isAfter(last) ? last : start, end: end.isAfter(last) ? last : end));
      if (r == null || !mounted) return;
      a = dayOf(r.start);
      b = dayOf(r.end);
    }
    setState(() { period = p; from = a; to = b; shown = 0; message = null; });
  }

  void _option(String key, bool value) {
    setState(() {
      switch (key) { case 'days': days = value; case 'pay': pay = value; case 'sign': sign = value; default: team = value; }
      message = null;
    });
    widget.edit((s) => saveStaffSlipSettings(s, {key: value}));
  }

  Future<void> _print(List<String> slips) async {
    setState(() { busy = true; message = null; });
    var done = 0;
    String? error;
    for (final text in slips) {
      try {
        await widget.print(text);
        done++;
      } catch (e) {
        error = '$e'.replaceFirst('FormatException: ', '');
        break;
      }
    }
    if (error == null && StaffSlipSettings.of(widget.read()).error != null) {
      widget.edit((s) => saveStaffSlipSettings(s, {'error': null}));
    }
    if (!mounted) return;
    setState(() { busy = false; failed = error != null;
      message = error == null ? '$done fiş yazıcıya gönderildi.' : '$done fiş gönderildi, sonra durdu: $error'; });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.read(), settings = state['settings'] as Map?, cfg = StaffSlipSettings.of(state);
    final found = staffSlipPeople(state, from, to, now: now);
    final all = [for (final e in asMaps(state['employees']))
      if (isPayrollEligible(e) && (e['active'] == true || found.contains(e['id']))) e];
    final ids = people == null ? found : [for (final e in all) if (people!.contains(e['id'])) e['id'] as int];
    final slips = [
      for (final id in ids) staffSlipText(state, id, from, to, now: now, days: days, pay: pay, sign: sign),
      if (team && ids.length > 1) staffTeamSlipText(state, ids, from, to, now: now, pay: pay),
    ];
    final at = slips.isEmpty ? 0 : shown.clamp(0, slips.length - 1);
    final printer = '${settings?['printerName'] ?? ''}'.trim();
    Widget toggle(String key, String title, String note, bool value) => SwitchListTile(
      key: ValueKey('slip-$key'), dense: true, contentPadding: EdgeInsets.zero, value: value,
      title: Text(title), subtitle: Text(note), onChanged: busy ? null : (v) => _option(key, v));
    final filters = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      const Text('DÖNEM', style: Ledger.caps),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: [for (final p in _periods) ChoiceChip(
        key: ValueKey('slip-period-$p'), label: Text(p), selected: period == p, onSelected: busy ? null : (_) => _pick(p))]),
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(_period(from, to),
        key: const ValueKey('slip-range'), style: Ledger.small)),
      const SizedBox(height: 14),
      const Text('PERSONEL', style: Ledger.caps),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: [
        FilterChip(key: const ValueKey('slip-everyone'), label: const Text('Çalışan herkes'), selected: people == null,
          onSelected: busy ? null : (_) => setState(() { people = null; shown = 0; message = null; })),
        for (final e in all) FilterChip(key: ValueKey('slip-person-${e['id']}'), label: Text('${e['name']}'),
          selected: people?.contains(e['id']) ?? false,
          onSelected: busy ? null : (on) => setState(() {
            final next = {...?people};
            on ? next.add(e['id'] as int) : next.remove(e['id']);
            people = next.isEmpty ? null : next;
            shown = 0; message = null;
          })),
      ]),
      const SizedBox(height: 14),
      const Text('FİŞTE NE OLSUN', style: Ledger.caps),
      Material(type: MaterialType.transparency, child: Column(children: [
        toggle('days', 'Gün gün saatler', 'Başlangıç, bitiş ve süre', days),
        toggle('pay', 'Maaş ve ödemeler', 'Ücret, maaş, avanslar, kalan ödeme, dükkan için aldıkları', pay),
        toggle('sign', 'İmza yeri', 'Elden ödemede personel imzalar', sign),
        toggle('team', 'Ekip özeti fişi', 'Birden çok kişide sona bir özet ekler', team),
      ])),
      const SizedBox(height: 10),
      const Text('OTOMATİK', style: Ledger.caps),
      Material(type: MaterialType.transparency, child: SwitchListTile(key: const ValueKey('slip-auto'), dense: true,
        contentPadding: EdgeInsets.zero, value: cfg.auto, title: const Text('Her Pazartesi kendiliğinden yazdır'),
        subtitle: Text('POS saat ${cfg.from}’den sonra ilk açıldığında geçen haftanın fişleri çıkar. '
          'Pazartesi kapalıysa ilk açılan günde.'),
        onChanged: busy ? null : (v) {
          widget.edit((s) => saveStaffSlipSettings(s, {'auto': v}));
          setState(() {});
        })),
      if (cfg.auto) Align(alignment: Alignment.centerLeft, child: DropdownButton<String>(
        key: const ValueKey('slip-from'), value: cfg.from,
        items: [for (final t in {for (var h = 6; h <= 16; h++) '${'$h'.padLeft(2, '0')}:00', cfg.from}.toList()..sort())
          DropdownMenuItem(value: t, child: Text('En erken $t'))],
        onChanged: busy ? null : (v) {
          widget.edit((s) => saveStaffSlipSettings(s, {'from': v}));
          setState(() {});
        })),
      if (cfg.error != null) Padding(padding: const EdgeInsets.only(top: 8),
        child: LedgerNote(cfg.error!, title: 'Son otomatik yazdırma tamamlanmadı', color: Ledger.debit)),
    ]);
    final preview = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (slips.length > 1) Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(key: const ValueKey('slip-prev'), tooltip: 'Önceki fiş', icon: const Icon(Icons.chevron_left),
          onPressed: at == 0 ? null : () => setState(() => shown = at - 1)),
        Text('Fiş ${at + 1} / ${slips.length}', style: Ledger.small),
        IconButton(key: const ValueKey('slip-next'), tooltip: 'Sonraki fiş', icon: const Icon(Icons.chevron_right),
          onPressed: at == slips.length - 1 ? null : () => setState(() => shown = at + 1)),
      ]),
      Expanded(child: slips.isEmpty
        ? const Center(child: Text('Bu dönemde mesai veya ödeme kaydı yok.', textAlign: TextAlign.center, style: Ledger.small))
        : SingleChildScrollView(child: ReceiptPreview(key: ValueKey('slip-preview-$at'), text: slips[at], settings: settings))),
    ]);
    return Dialog(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 860, maxHeight: 760), child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const LedgerHead(title: 'Saat ve Maaş Fişi', subtitle: 'Mali fiş değildir. Ödeme kaydetmez.'),
        const SizedBox(height: 12),
        Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: SingleChildScrollView(child: filters)),
          const SizedBox(width: 24),
          SizedBox(width: 330, child: preview),
        ])),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Text(message ?? (printer.isEmpty ? 'Önce Ayarlar › Yazıcı’dan yazıcı seçin.' : ''),
            key: const ValueKey('slip-message'), style: TextStyle(fontWeight: FontWeight.w600,
              color: message == null || failed ? Ledger.debit : Ledger.credit))),
          TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Kapat')),
          const SizedBox(width: 8),
          FilledButton.icon(key: const ValueKey('slip-print'),
            onPressed: busy || slips.isEmpty || printer.isEmpty ? null : () => _print(slips),
            icon: const Icon(Icons.print_outlined, size: 18),
            label: Text(busy ? 'Yazdırılıyor…' : '${slips.length} Fiş Yazdır')),
        ]),
      ]))));
  }
}
