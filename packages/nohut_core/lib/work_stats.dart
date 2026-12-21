/// Owner 2026-12-21: hours and money per week and per month, with the change
/// against the previous week / month, identical on the POS, the PWA and the
/// APK. Pure calendar arithmetic on Istanbul business days (YYYY-MM-DD);
/// amounts are integer kuruş. Callers turn their own records into entries.
library;

/// One Mesai record (or a fixed weekly amount) on a business day.
/// [centMinutes] is pay × 60 (kuruş-per-hour × minutes), so a span is
/// rounded half-up once, exactly like the POS weekly payroll; null when the
/// pay for those minutes is unknown (no rate). Use [WorkEntry.hourly] and
/// [WorkEntry.fixed].
class WorkEntry {
  const WorkEntry(this.day, this.minutes, this.centMinutes);
  WorkEntry.hourly(this.day, this.minutes, int? rateCents)
      : centMinutes = rateCents == null ? null : rateCents * minutes;
  WorkEntry.fixed(this.day, int cents) : minutes = 0, centMinutes = cents * 60;
  final String day;
  final int minutes;
  final int? centMinutes;
}

/// Totals for one span of days. [cents] is null if any minute in it has no
/// known pay; [days] counts the distinct days worked.
class WorkTotals {
  const WorkTotals(this.minutes, this.cents, this.days);
  final int minutes;
  final int? cents;
  final int days;
}

class WorkStats {
  const WorkStats({required this.week, required this.lastWeekToDate, required this.lastWeek,
      required this.month, required this.lastMonthToDate, required this.lastMonth,
      required this.weekStart, required this.dailyMinutes});
  /// This week Monday → today, and last week Monday → the same weekday.
  final WorkTotals week, lastWeekToDate, lastWeek;
  /// This month 1st → today, last month 1st → the same day (or its end).
  final WorkTotals month, lastMonthToDate, lastMonth;
  final String weekStart;
  /// Minutes per day of this week (Monday first), for the graph.
  final List<int> dailyMinutes;
}

DateTime _d(String day) => DateTime.utc(
    int.parse(day.substring(0, 4)), int.parse(day.substring(5, 7)), int.parse(day.substring(8, 10)));
String _s(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String statsAddDays(String day, int n) => _s(_d(day).add(Duration(days: n)));
String statsMonday(String day) => statsAddDays(day, -(_d(day).weekday - 1));

WorkTotals workTotals(Iterable<WorkEntry> entries, String from, String to) {
  var minutes = 0, cents = 0;
  var known = true;
  final days = <String>{};
  for (final e in entries) {
    if (e.day.compareTo(from) < 0 || e.day.compareTo(to) > 0) continue;
    minutes += e.minutes;
    if (e.minutes > 0) days.add(e.day);
    if (e.centMinutes == null) {
      if (e.minutes > 0) known = false;
    } else {
      cents += e.centMinutes!;
    }
  }
  return WorkTotals(minutes, known ? (cents + 30) ~/ 60 : null, days.length);
}

/// The first day of the months [today] sits in and the one before.
(String, String, String) statsMonths(String today) {
  final t = _d(today);
  final first = DateTime.utc(t.year, t.month, 1);
  final prevFirst = DateTime.utc(t.year, t.month - 1, 1);
  return (_s(first), _s(prevFirst), _s(first.subtract(const Duration(days: 1))));
}

WorkStats workStats(List<WorkEntry> entries, String today) {
  final monday = statsMonday(today);
  final elapsed = _d(today).difference(_d(monday)).inDays;
  final lastMonday = statsAddDays(monday, -7);
  final (first, prevFirst, prevLast) = statsMonths(today);
  final dayOfMonth = _d(today).day;
  final prevSame = _d(prevLast).day < dayOfMonth
      ? prevLast : statsAddDays(prevFirst, dayOfMonth - 1);
  return WorkStats(
    week: workTotals(entries, monday, today),
    lastWeekToDate: workTotals(entries, lastMonday, statsAddDays(lastMonday, elapsed)),
    lastWeek: workTotals(entries, lastMonday, statsAddDays(monday, -1)),
    month: workTotals(entries, first, today),
    lastMonthToDate: workTotals(entries, prevFirst, prevSame),
    lastMonth: workTotals(entries, prevFirst, prevLast),
    weekStart: monday,
    dailyMinutes: [
      for (var i = 0; i < 7; i++)
        workTotals(entries, statsAddDays(monday, i), statsAddDays(monday, i)).minutes,
    ],
  );
}

/// Whole-percent change, null when there is nothing to compare with.
int? statsChange(int? now, int? before) =>
    now == null || before == null || before == 0 ? null : ((now - before) * 100 / before).round();

/// "▲ %12" / "▼ %5" / "= %0", or null.
String? statsChangeLabel(int? now, int? before) {
  final c = statsChange(now, before);
  if (c == null) return null;
  return '${c > 0 ? '▲' : c < 0 ? '▼' : '='} %${c.abs()}';
}
