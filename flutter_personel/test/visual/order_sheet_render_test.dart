// Order sheet with Ödeme Al / Hesabı Kapat (owner 2026-12-21). Synthetic order.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/home.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart';

import 'render_harness.dart';

class _Api extends NohutApi {
  Map<String, dynamic> next = {};
  @override
  Future<Map<String, dynamic>> bootstrap() async => {'revision': 1, 'state': next, 'serverId': 's'};
}

void main() {
  setUpAll(loadNohutFonts);
  for (final (name, paid) in [('unpaid', 0), ('paid', 60000)]) {
    for (final mode in [Brightness.dark, Brightness.light]) {
      testWidgets('order sheet $name ${mode.name}', (t) async {
        final api = _Api();
        final c = PersonelController(api, StaffNotifications());
        api.next = {
          'employees': [{'id': 1, 'name': 'Test Personel', 'active': true}],
          'localMenu': <dynamic>[],
          'orders': [{'id': 18, 'source': 'Masa', 'table': 3, 'dailyNumber': 18,
            'createdAt': DateTime.now().toUtc().subtract(const Duration(minutes: 35)).toIso8601String(),
            'totalCents': 60000, 'paidCents': paid, 'dueCents': 60000 - paid,
            'batches': [{'lines': [{'qty': 2, 'name': '2’li Menü', 'price': 250}, {'qty': 1, 'name': 'Ayran', 'price': 100, 'note': 'buzlu'}]}]}],
        };
        c.state = api.next;
        c.online = true;
        addTearDown(c.dispose);
        await renderScreen(t, 'order-sheet-$name-${mode.name}', MaterialApp(
          debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
          home: StaffHome(controller: c, onUnpair: () {})), brightness: mode, before: (t) async {
          await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Siparişler')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const ValueKey('board-order-18')).first);
          await t.pumpAndSettle();
        });
        expect(t.takeException(), isNull);
      });
    }
  }
}
