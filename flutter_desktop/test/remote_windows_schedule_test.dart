import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/remote_windows_schedule.dart';
import 'package:nohut_falafel_desktop/remote_windows_supabase.dart';

void main() {
  testWidgets('restaurant week preserves overnight shift and day off', (tester) async {
    await tester.pumpWidget(MaterialApp(home: RemoteWindowsSchedule(
      businessDay: DateTime.utc(2026, 12, 1),
      load: (from, to) async {
        expect(from, '2026-11-30');
        expect(to, '2026-12-06');
        return {'from': from, 'to': to, 'syncMeta': {'stale': true},
          'plans': [
            {'employeeName': 'Synthetic A', 'date': from, 'start': '20:00',
              'end': '01:00', 'endsNextDay': true, 'dayOff': false},
            {'employeeName': 'Synthetic B', 'date': from, 'dayOff': true},
          ]};
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('20:00 – 01:00 (+1)'), findsOneWidget);
    expect(find.text('İzinli'), findsOneWidget);
    expect(find.textContaining('güncelliği doğrulanmadı'), findsOneWidget);
    expect(find.textContaining('Mesai ve maaş hesabı değildir'), findsOneWidget);
  });

  testWidgets('changing week hides stale plans and rejects wrong range', (tester) async {
    final pending = Completer<RemoteJson>();
    final requests = <String>[];
    await tester.pumpWidget(MaterialApp(home: RemoteWindowsSchedule(
      businessDay: DateTime.utc(2026, 12, 1),
      load: (from, to) {
        requests.add(from);
        if (requests.length == 1) return Future.value({'from': from, 'to': to,
          'plans': [{'employeeName': 'Old week only', 'date': from, 'dayOff': true}]});
        return pending.future;
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('Old week only'), findsOneWidget);
    await tester.tap(find.text('Sonraki hafta'));
    await tester.pump();
    expect(find.text('Old week only'), findsNothing);
    pending.complete({'from': '2026-11-30', 'to': '2026-12-06', 'plans': []});
    await tester.pumpAndSettle();
    expect(requests, ['2026-11-30', '2026-12-07']);
    expect(find.text('Vardiya dönemi doğrulanamadı.'), findsOneWidget);
  });
}
