import 'package:nohut_core/work_stats.dart';
import 'package:test/test.dart';

void main() {
  test('week and month totals with change against the same span before', () {
    final e = <WorkEntry>[
      WorkEntry.hourly('2026-12-14', 600, 10000), // last week Mon
      WorkEntry.hourly('2026-12-15', 300, 10000), // last week Tue
      WorkEntry.hourly('2026-12-19', 300, 10000), // last week Sat (after same span)
      WorkEntry.hourly('2026-12-21', 480, 10000), // this Mon
      WorkEntry.hourly('2026-12-22', 240, 10000), // this Tue (today)
      WorkEntry.hourly('2026-11-02', 120, 10000),
      WorkEntry.hourly('2026-11-25', 60, null),
    ];
    final s = workStats(e, '2026-12-22');
    expect(s.weekStart, '2026-12-21');
    expect(s.week.minutes, 720);
    expect(s.week.cents, 120000);
    expect(s.lastWeekToDate.minutes, 900);
    expect(s.lastWeek.minutes, 1200);
    expect(statsChangeLabel(s.week.minutes, s.lastWeekToDate.minutes), '▼ %20');
    expect(s.month.minutes, 600 + 300 + 300 + 720);
    expect(s.lastMonthToDate.minutes, 120);
    expect(s.lastMonth.cents, isNull); // a record without a rate
    expect(s.dailyMinutes.take(2), [480, 240]);
    // Half-up once per span: 8 h@100 + 8 h@120 = 1760 TL (owner example).
    expect(workTotals([WorkEntry.hourly('2026-12-21', 480, 10000), WorkEntry.hourly('2026-12-22', 480, 12000)],
        '2026-12-21', '2026-12-27').cents, 176000);
    expect(workTotals([WorkEntry.fixed('2026-12-21', 500000)], '2026-12-21', '2026-12-21').cents, 500000);
  });

  test('31st compares with the end of a shorter month', () {
    final s = workStats(const [WorkEntry('2026-11-30', 60, 60)], '2026-12-31');
    expect(s.lastMonthToDate.minutes, 60);
    expect(statsMonths('2026-01-10'), ('2026-01-01', '2025-12-01', '2025-12-31'));
  });
}
