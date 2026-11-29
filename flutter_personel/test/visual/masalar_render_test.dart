// Masalar on the phone: same drawn plan as Windows (door, seating area,
// chairs, free / busy / paid colours). Checked at 320/360/390/430 dp,
// light + dark, large text. Every table must stay tappable.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/floor_plan_view.dart';
import 'package:nohut_personel/home.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart';

import 'render_harness.dart';
import 'screens_render_test.dart' show staffController;

Widget app({double scale = 1}) {
  final a = NohutApi(client: MockClient((r) async => http.Response(jsonEncode({}), 404)));
  a..host = 'http://192.168.1.5:8787'..token = 'x' * 40..serverId = 'synthetic'..session = 'synthetic'
    ..sessionInfo = {'session': {'status': 'ok', 'employeeId': 7, 'username': 'personela'}};
  final c = PersonelController(a, StaffNotifications())..state = staffController().state..online = true;
  final now = DateTime.now().toUtc();
  c.state['orders'] = [
    {'id': 1, 'source': 'Masa', 'table': 2, 'totalCents': 28000, 'paidCents': 0, 'dueCents': 28000,
      'createdAt': now.subtract(const Duration(minutes: 25)).toIso8601String()},
    {'id': 2, 'source': 'Masa', 'table': 3, 'totalCents': 54050, 'paidCents': 54050, 'dueCents': 0,
      'createdAt': now.subtract(const Duration(minutes: 70)).toIso8601String()},
    {'id': 3, 'source': 'Masa', 'table': 4, 'totalCents': 125000, 'paidCents': 20000, 'dueCents': 105000,
      'createdAt': now.subtract(const Duration(minutes: 110)).toIso8601String()},
    {'id': 4, 'source': 'Gel-Al'},
  ];
  c.state['floorPlan'] = {
    '1': {'x': .456, 'y': .130, 'width': .143, 'height': .135},
    '2': {'x': .255, 'y': .165, 'width': .130, 'height': .113},
    '3': {'x': .265, 'y': .424, 'width': .343, 'height': .174},
    '4': {'x': .261, 'y': .710, 'width': .346, 'height': .178},
    '5': {'x': .032, 'y': .676, 'width': .076, 'height': .148},
  };
  return MaterialApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: StaffHome(controller: c, onUnpair: () {}));
}

void main() {
  setUpAll(loadNohutFonts);
  for (final (w, h) in [(320.0, 640.0), (360.0, 740.0), (390.0, 844.0), (430.0, 932.0)]) {
    for (final mode in Brightness.values) {
      final m = mode == Brightness.light ? 'light' : 'dark';
      testWidgets('masalar ${w.toInt()} $m', (t) async {
        await renderScreen(t, 'masalar-${w.toInt()}-$m', app(), size: Size(w, h), brightness: mode,
          before: (t) async {
            await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Masalar')));
            await t.pumpAndSettle();
          });
        expect(t.takeException(), isNull);
        expect(find.byKey(const ValueKey('floor-canvas')), findsOneWidget);
        for (var n = 1; n <= 5; n++) {
          final r = t.getRect(find.byKey(ValueKey('floor-table-$n')));
          expect(r.width, greaterThanOrEqualTo(44), reason: 'table $n width');
          expect(r.height, greaterThanOrEqualTo(40), reason: 'table $n height');
        }
      });
    }
  }
  testWidgets('masalar large text 1.3x', (t) async {
    await renderScreen(t, 'masalar-360-large', app(scale: 1.3), size: const Size(360, 740),
      before: (t) async {
        await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Masalar')));
        await t.pumpAndSettle();
      });
    expect(t.takeException(), isNull);
  });
  test('plan parsing falls back to Windows defaults', () {
    expect(floorRects(null)[3]!.width, closeTo(.343, 1e-9));
    expect(floorRects({'3': {'x': 2, 'y': 0, 'width': .3, 'height': .1}})[3]!.left, .265);
    expect(floorRects({'1': {'x': .1, 'y': .1, 'width': .2, 'height': .2}})[1]!.left, .1);
  });
}
