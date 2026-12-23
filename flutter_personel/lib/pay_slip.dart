/// Mesai ve maaş fişi on the phones (owner 2026-12-24): the numbers of the
/// slip Nohut POS prints, for any period. The rules are those of
/// flutter_desktop/lib/staff_slip.dart: whole weeks come from the payroll
/// summary and have a balance; for a part of a week only the hours are priced
/// and the payments are the ones made on those days.
library;

import 'cloud_link.dart' hide Json;
import 'cloud_work.dart' show cloudWork;
import 'money_page.dart' show loadMoney, receivedNow;
import 'pos_api.dart' show Json, rows;
import 'team_week.dart' show loadTeamWeek;
import 'work_overlay.dart' show overlayPay;
import 'work_page.dart' show WorkFormat;

int _i(Object? v) => v is num ? v.toInt() : 0;

/// One Mesai; [to] is null while its Bitiş is missing.
typedef SlipWork = ({String day, String from, String? to, int minutes});

/// What is known of one person in one week.
class SlipSource {
  SlipSource({this.work = const [], this.pay, this.payments = const []});
  final List<SlipWork> work;
  /// financialStatus, earnedCents, paidCents, remainingCents, overpaidCents,
  /// payType and rateCents.
  final Json? pay;
  /// Payments of that week.
  final List<Json> payments;
}

class SlipPerson {
  SlipPerson(this.id, this.name, {required this.weeks, this.paidOn = const [], this.claims = const [], this.pays = true});
  final String id, name;
  /// By Monday.
  final Map<String, SlipSource> weeks;
  /// Every payment known, to find the ones made in a part of a week.
  final List<Json> paidOn;
  final List<Json> claims;
  /// False when the wage may not be shown or the person is not on the payroll.
  final bool pays;
}

class SlipWeek {
  SlipWeek(this.from, this.to, this.days, this.minutes, this.pay);
  /// The part of the week inside the period.
  final String from, to;
  /// Seven days from Monday: minutes and hours.
  final List<({String day, int minutes, List<SlipWork> work})> days;
  final int minutes;
  /// Only when the period is made of whole weeks.
  final Json? pay;
  bool get worked => days.any((d) => d.work.isNotEmpty);
}

class PaySlip {
  PaySlip._({required this.name, required this.from, required this.to, required this.pays, required this.minutes, required this.days,
    required this.open, required this.earned, required this.note, required this.rate, required this.rateChanged,
    required this.paid, required this.remaining, required this.payments, required this.bought, required this.weeks});
  final String name, from, to;
  final bool pays, open, rateChanged;
  final int minutes, days, paid;
  final int? earned, remaining;
  /// Why there is no wage.
  final String? note;
  final (String, int)? rate;
  /// Oldest first.
  final List<Json> payments, bought;
  final List<SlipWeek> weeks;
  int get boughtCents => bought.fold(0, (n, c) => n + _i(c['amountCents']));
  int? get balance => remaining == null ? null : remaining! + boughtCents;
  bool get empty => weeks.isEmpty && payments.isEmpty && bought.isEmpty;

  factory PaySlip.of(SlipPerson p, String from, String to) {
    final whole = WorkFormat.mondayOf(from) == from && WorkFormat.addDays(WorkFormat.mondayOf(to), 6) == to;
    bool inside(Object? day) => '$day'.compareTo(from) >= 0 && '$day'.compareTo(to) <= 0;
    int? earned = 0, remaining = whole ? 0 : null;
    var paid = 0, minutes = 0, open = false;
    String? note;
    final rates = <(String, int)>{}, worked = <String>{};
    final weeks = <SlipWeek>[];
    var payments = <Json>[];
    for (final week in slipWeeks(from, to)) {
      final source = p.weeks[week] ?? SlipSource(), sunday = WorkFormat.addDays(week, 6), pay = source.pay;
      final work = [for (final w in source.work) if (inside(w.day)) w]..sort((a, b) => '${a.day} ${a.from}'.compareTo('${b.day} ${b.from}'));
      final here = work.fold<int>(0, (n, w) => n + (w.to == null ? 0 : w.minutes));
      minutes += here;
      worked.addAll([for (final w in work) w.day]);
      if (work.any((w) => w.to == null)) open = true;
      final type = pay?['payType'], cents = pay?['rateCents'];
      if (here > 0 && type is String && cents is int) rates.add((type, cents));
      final status = pay?['financialStatus'];
      if (p.pays) {
        if (from.compareTo(week) <= 0 && to.compareTo(sunday) >= 0) {
          final sum = pay == null || status == 'Çalışma kaydı yok' ? (here == 0 ? 0 : null) : pay['earnedCents'] as int?;
          if (sum == null) note = 'Ücret belirlenmedi';
          earned = earned == null || sum == null ? null : earned + sum;
          if (whole) {
            paid += _i(pay?['paidCents']);
            final left = sum == null ? null : _i(pay?['remainingCents']);
            remaining = remaining == null || left == null ? null : remaining + left;
            payments.addAll(source.payments);
          }
        } else if (here > 0) {
          // Part of a week: only hours can be priced.
          if (type is! String || cents is! int) { note = 'Ücret belirlenmedi'; }
          else if (type != 'Saatlik') { note = 'Haftalık sabit ücret yalnız tam haftada hesaplanır'; }
          earned = earned == null || note != null ? null : earned + (here * (cents as int) + 30) ~/ 60;
        }
      }
      final money = whole && p.pays && pay != null && status != 'Çalışma kaydı yok' ? pay : null;
      if (work.isEmpty && money == null) continue;
      weeks.add(SlipWeek(week.compareTo(from) < 0 ? from : week, sunday.compareTo(to) > 0 ? to : sunday, [
        for (var i = 0; i < 7; i++) () {
          final day = WorkFormat.addDays(week, i), list = [for (final w in work) if (w.day == day) w];
          return (day: day, minutes: list.fold<int>(0, (n, w) => n + (w.to == null ? 0 : w.minutes)), work: list);
        }()], here, money));
    }
    if (!whole && p.pays) {
      payments = [for (final x in p.paidOn) if (inside(x['paidOn'])) x];
      paid = payments.fold(0, (n, x) => n + _i(x['amountCents']));
    }
    // A corrected payment and its correction cancel out.
    final ids = {for (final x in payments) if (x['id'] != null) x['id']};
    final undone = {for (final x in payments) if (x['reverses'] != null && ids.contains(x['reverses'])) x['reverses']};
    payments = [for (final x in payments) if (!undone.contains(x['id'] ?? x) && !undone.contains(x['reverses'] ?? x)) x]
      ..sort((a, b) => '${a['paidOn']}'.compareTo('${b['paidOn']}'));
    return PaySlip._(name: p.name, from: from, to: to, pays: p.pays, minutes: minutes, days: worked.length, open: open,
      earned: p.pays ? earned : null, note: note, rate: rates.length == 1 ? rates.single : null, rateChanged: rates.length > 1,
      paid: paid, remaining: p.pays ? remaining : null, payments: payments, weeks: weeks,
      // As on the printed slip: what the shop still has to pay back.
      bought: [for (final c in p.claims) if (p.pays && c['kind'] == 'masraf' && c['state'] == 'open' && inside(c['date'])) c]
        ..sort((a, b) => '${a['date']}'.compareTo('${b['date']}')));
  }
}

/// The Mondays a period touches.
List<String> slipWeeks(String from, String to) => [
  for (var w = WorkFormat.mondayOf(from); w.compareTo(to) <= 0; w = WorkFormat.addDays(w, 7)) w];

/// A period can start this many days ago: older payments are not on the phone.
const slipDaysBack = 120;

/// Reads each week once and keeps it for the next period.
class SlipStore {
  SlipStore(this.link, {required this.team});
  final CloudLink link;
  /// Everybody (Yönetici) or only the signed-in person.
  final bool team;
  Json? _money;
  final _own = <String, Json>{};
  final _payroll = <String, Json>{};
  final _hours = <String, Map<String, ({String name, List<SlipWork> work})>>{};

  void forget() { _money = null; _own.clear(); _payroll.clear(); _hours.clear(); }

  Future<List<SlipPerson>> load(String from, String to) async {
    final weeks = slipWeeks(from, to);
    _money ??= await loadMoney(link);
    // A few at a time: a month is six weeks.
    Future<void> each(List<String> all, Future<void> Function(String week) read) async {
      for (var i = 0; i < all.length; i += 4) { await Future.wait([for (final w in all.skip(i).take(4)) read(w)]); }
    }
    if (!team) {
      await each([for (final w in weeks) if (!_own.containsKey(w)) w], (w) async {
        final (status, body) = await cloudWork(link, 'GET', 'week', query: {'weekStart': w});
        if (status != 200 || body['week'] is! Map) throw FormatException('${body['message'] ?? 'Mesai yüklenemedi.'}');
        _own[w] = Map<String, dynamic>.from(body['week'] as Map);
      });
      return [_ownPerson(weeks)];
    }
    // A payment is often made in the weeks after the work.
    final whole = weeks.first == from && WorkFormat.addDays(weeks.last, 6) == to;
    final pay = [if (!whole) for (var i = 4; i > 0; i--) WorkFormat.addDays(weeks.first, -7 * i), ...weeks];
    await Future.wait([
      each([for (final w in pay) if (!_payroll.containsKey(w)) w], (w) async {
        final r = await link.read('nohut_payroll_week', {'p_week_start': w});
        if (r['rows'] is! List) throw const FormatException('Maaş bilgileri alınamadı. Bağlantınızı kontrol edip tekrar deneyin.');
        _payroll[w] = r;
      }),
      each([for (final w in weeks) if (!_hours.containsKey(w)) w], (w) async {
        final t = await loadTeamWeek(link, w);
        _hours[w] = {for (final p in t.people) p.id: (name: p.name, work: [for (final s in p.shifts)
          (day: s.day, from: s.from, to: s.to, minutes: s.open ? 0 : s.minutes(DateTime.now()))])};
      }),
    ]);
    return _teamPeople(weeks, pay);
  }

  SlipPerson _ownPerson(List<String> weeks) {
    final d = _money!;
    var pays = false;
    final map = <String, SlipSource>{};
    var name = '', id = '';
    for (final w in weeks) {
      final week = _own[w]!, who = week['employee'] as Map? ?? const {};
      name = '${who['name'] ?? name}';
      id = '${who['id'] ?? id}';
      final pay = week['pay'] is Map ? Map<String, dynamic>.from(week['pay'] as Map) : null;
      if (pay != null && pay['payrollEligible'] != false) pays = true;
      map[w] = SlipSource(pay: pay, payments: rows(week['payments']), work: [for (final x in rows(week['work'])) if (x['voided'] != true)
        (day: '${x['date']}', from: '${x['from']}', to: x['to'] as String?, minutes: _i(x['minutes']))]);
    }
    return SlipPerson(id, name, weeks: map, pays: pays, paidOn: receivedNow(d['payments'], d['received']), claims: rows(d['claims']));
  }

  List<SlipPerson> _teamPeople(List<String> weeks, List<String> payWeeks) {
    final d = _money!, names = <String, String>{};
    for (final w in weeks) {
      for (final r in rows(_payroll[w]!['rows'])) { names.putIfAbsent('${r['employeeId']}', () => '${r['name']}'); }
    }
    final people = <SlipPerson>[];
    for (final MapEntry(key: id, value: name) in names.entries) {
      List<Json> mine(Object? list) => [for (final x in rows(list)) if ('${x['employeeId']}' == id) x];
      final waiting = mine(d['teamReceived']);
      // The phone's own number of a payment, to find the one it corrects.
      List<Json> payments(String w) => [for (final p in mine(_payroll[w]?['payments']))
        {...p, 'weekStart': w, if ('${p['id']}'.startsWith('pp_')) 'requestId': '${p['id']}'.substring(3)}];
      final map = <String, SlipSource>{};
      for (final w in weeks) {
        final row = mine(_payroll[w]!['rows']).firstOrNull, work = _hours[w]![id]?.work ?? const <SlipWork>[];
        final rate = row?['rate'] is Map ? row!['rate'] as Map : null;
        final closed = work.fold<int>(0, (n, x) => n + x.minutes);
        final (pay, list) = overlayPay(row == null ? null : {...row, 'payType': rate?['payType'], 'rateCents': rate?['rateCents']},
          {'payments': payments(w), 'received': waiting}, w,
          // Hours written on a phone while Nohut POS is off.
          minutes: row == null || row['legacy'] == true || closed == 0 ? 0 : closed - _i(row['minutes']));
        map[w] = SlipSource(work: work, pay: pay, payments: list);
      }
      people.add(SlipPerson(id, name, weeks: map, claims: mine(d['team']),
        paidOn: receivedNow([for (final w in payWeeks) ...payments(w)], waiting)));
    }
    return people;
  }
}
