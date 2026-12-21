import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/work_stats.dart';
import 'package:nohut_personel/my_work_stats.dart';

// Synthetic weeks only.
void main() {
  test('own weeks become hours and pay; fixed weeks pay once', () {
    final weeks = [
      {'weekStart': '2026-12-14', 'pay': {'payType': 'Saatlik', 'rateCents': 10000},
        'work': [{'date': '2026-12-15', 'minutes': 240}, {'date': '2026-12-16', 'minutes': 60, 'voided': true}]},
      {'weekStart': '2026-12-21', 'pay': {'payType': 'Saatlik', 'rateCents': 12000},
        'work': [{'date': '2026-12-21', 'minutes': 480}, {'date': '2026-12-22', 'minutes': 480}]},
      {'weekStart': '2026-11-23', 'pay': {'payType': 'Haftalık Sabit', 'rateCents': 500000},
        'work': [{'date': '2026-11-24', 'minutes': 300}, {'date': '2026-11-25', 'minutes': 300}]},
    ];
    final s = workStats(myWorkEntries(weeks), '2026-12-22');
    expect(s.week.minutes, 960);
    expect(s.week.cents, 192000);
    expect(s.lastWeekToDate.minutes, 240);
    expect(s.lastMonth.cents, 500000);
    expect(myStatsWeeks('2026-12-22').first, '2026-10-26');
    expect(myStatsWeeks('2026-12-22').last, '2026-12-21');
  });

  test('no pay shown → unknown money', () {
    final s = workStats(myWorkEntries([{'work': [{'date': '2026-12-21', 'minutes': 60}]}]), '2026-12-21');
    expect(s.week.minutes, 60);
    expect(s.week.cents, isNull);
  });
}
