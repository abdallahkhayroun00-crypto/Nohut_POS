import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/remote_windows_dashboard.dart';
import 'package:nohut_falafel_desktop/remote_windows_supabase.dart';

void main() {
  testWidgets('overview shows only confirmed values and distinguishes unknown counts', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      RemoteWindowsDashboard.withLoader(loadOverview: () async => <String, dynamic>{
        'day': '2026-11-30', 'cashCents': 1250, 'cardCents': 250,
        'orderCount': 0, 'activeTables': 0, 'openAccounts': <Object>[],
      }),
    )));
    await tester.pumpAndSettle();
    expect(find.text('15.00 ₺'), findsOneWidget);
    expect(find.text('0'), findsNWidgets(3));
    await tester.scrollUntilVisible(find.text('Sipariş verisi henüz alınamadı.'), 150);
    expect(find.text('Sipariş verisi henüz alınamadı.'), findsOneWidget);
    expect(find.textContaining('güncelliği henüz doğrulanmadı'), findsOneWidget);
  });

  testWidgets('refresh hides previous values and failure does not show stale receipts', (tester) async {
    final next = Completer<RemoteJson>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      RemoteWindowsDashboard.withLoader(loadOverview: () {
        if (++calls == 1) return Future.value(<String, dynamic>{
          'cashCents': 12345, 'cardCents': 0, 'orders': <Object>[],
        });
        return next.future;
      }),
    )));
    await tester.pumpAndSettle();
    expect(find.text('123.45 ₺'), findsNWidgets(2));
    expect(find.text('—'), findsWidgets);
    await tester.tap(find.text('Yenile'));
    await tester.pump();
    expect(find.text('123.45 ₺'), findsNothing);
    next.completeError(StateError('synthetic unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('123.45 ₺'), findsNothing);
    expect(find.textContaining('Veriler alınamadı.'), findsOneWidget);
  });

  testWidgets('valid hourly buckets keep their hour and team uses manual minutes', (tester) async {
    final hourly = List<int>.filled(24, 0)..[18] = 7;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      RemoteWindowsDashboard.withLoader(loadOverview: () async => <String, dynamic>{
        'hourly': hourly,
        'team': {'planned': [<String, dynamic>{}], 'actualMinutes': 125},
      }),
    )));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('2 sa 5 dk'), 100);
    expect(find.text('2 sa 5 dk'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('En yoğun saat 18:00 · 7 sipariş'), 100);
    expect(find.text('En yoğun saat 18:00 · 7 sipariş'), findsOneWidget);
  });

  testWidgets('malformed hourly projection never shifts hour positions', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      RemoteWindowsDashboard.withLoader(loadOverview: () async => <String, dynamic>{
        'hourly': <Object?>[0, null, 8],
      }),
    )));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Saatlik yoğunluk verisi henüz alınamadı.'), 100);
    expect(find.text('Saatlik yoğunluk verisi henüz alınamadı.'), findsOneWidget);
    expect(find.textContaining('En yoğun saat'), findsNothing);
  });
}
