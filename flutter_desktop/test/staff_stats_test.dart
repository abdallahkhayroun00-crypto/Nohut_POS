import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/work_stats.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/staff_stats.dart';
import 'package:nohut_falafel_desktop/workforce.dart';

// Synthetic staff, rates and hours only.
Json shift(String id, String day, String a, String b) => {'id': id, 'employeeId': 7,
  'start': instantOf(day, a).toIso8601String(), 'end': instantOf(day, b).toIso8601String(),
  'source': 'manual', 'breakMinutes': 0};

void main() {
  final now = DateTime.utc(2026, 12, 22, 15);
  Json state() => {...emptyPosState(),
    'employees': [{'id': 7, 'name': 'Demo Personel', 'active': true, 'payHistory': [
      {'effectiveFrom': '2026-11-01', 'payType': 'Saatlik', 'rateCents': 10000, 'setAt': 'a'},
      {'effectiveFrom': '2026-12-22', 'payType': 'Saatlik', 'rateCents': 12000, 'setAt': 'b'},
    ]}],
    'shifts': [
      shift('a', '2026-12-21', '10:00', '18:00'), shift('b', '2026-12-22', '10:00', '18:00'),
      shift('c', '2026-12-15', '10:00', '14:00'), shift('d', '2026-11-20', '10:00', '12:00'),
    ]};

  test('payroll example: 8 h@100 + 8 h@120 = 1760 TL; changes vs last week', () {
    final s = state();
    final st = workStats(employeeWorkEntries(s, asMaps(s['employees']).single, now), '2026-12-22');
    expect(st.week.minutes, 16 * 60);
    expect(st.week.cents, 176000);
    expect(st.lastWeekToDate.minutes, 4 * 60);
    expect(statsChangeLabel(st.week.minutes, st.lastWeekToDate.minutes), '▲ %300');
    expect(st.month.minutes, 20 * 60);
    expect(st.lastMonth.cents, 20000);
  });

  testWidgets('Genel Bakış Personel Özeti shows hours and money', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StaffStatsPanel(
      state: state(), businessDay: '2026-12-22', now: now))));
    expect(tester.widget<Text>(find.byKey(const ValueKey('stats-week-7-hours'))).data, '16 sa 00 dk');
    expect(tester.widget<Text>(find.byKey(const ValueKey('stats-week-7-money'))).data, formatTry(176000));
  });
}
