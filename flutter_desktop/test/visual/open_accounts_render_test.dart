// Açık Hesaplar with synthetic Gel-Al debts: summary tiles, sorting, an
// opened account with its orders. PNG only when NOHUT_RENDER_DIR is set.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/customer_accounts.dart';
import 'package:nohut_falafel_desktop/open_accounts_ui.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

import '../account_statement_test.dart' show fonts;
import 'pos_flow_render_test.dart' show shot;

Json order(int id, int? customer, String name, DateTime at, List<(String, int, int)> lines, {int paid = 0}) => {
  'id': id, 'dailyNumber': id, 'source': 'Gel-Al', 'createdAt': at.toIso8601String(),
  'customer': {'id': ?customer, 'name': name}, 'closed': false, 'events': <dynamic>[],
  'batches': [{'id': 1, 'lines': [for (final (n, q, p) in lines) {'name': n, 'qty': q, 'price': p / 100}]}],
  'payments': paid == 0 ? <dynamic>[] : [{'method': 'Nakit', 'amount': paid / 100}],
};

void main() {
  testWidgets('Açık Hesaplar: tiles, accounts, opened orders', (t) async {
    await fonts(t);
    await t.runAsync(() => (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load());
    final state = emptyPosState();
    final a = savePickupCustomer(state, name: 'Sentetik Ayşe', phone: '05320000001');
    final b = savePickupCustomer(state, name: 'Sentetik Mehmet', phone: '05320000002');
    state['orders'] = [
      order(4, a, 'Sentetik Ayşe', DateTime.utc(2026, 11, 20, 9), [('Falafel Porsiyon', 2, 21000), ('Ayran', 2, 4000)], paid: 10000),
      order(9, a, 'Sentetik Ayşe', DateTime.utc(2026, 12, 18, 9), [('Falafel Dürüm', 3, 14500)]),
      order(11, b, 'Sentetik Mehmet', DateTime.utc(2026, 12, 19, 9), [('Vegan Dürüm', 1, 14500)]),
      order(12, null, 'Kapıdaki müşteri', DateTime.utc(2026, 12, 19, 10), [('Humus', 1, 9000)]),
    ];
    t.view.physicalSize = const Size(1290, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final paid = <int>[];
    await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: NohutBrand.theme(),
        home: Scaffold(backgroundColor: NohutBrand.cream, body: SingleChildScrollView(padding: const EdgeInsets.all(24),
          child: OpenAccountsPanel(state: state, onOpenOrder: (_) {}, onPayOrder: (o) => paid.add(o['id'] as int),
              onPayAccount: (_) {}, onLinkCustomer: (_, _, _, _) {}, onPrintAccount: (_) {},
              onCorrectDate: (_, _, _, _) {})))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('accounts-total')), findsOneWidget);
    expect(find.text('Kısmi ödeme'), findsOneWidget);
    await t.tap(find.text('Sentetik Ayşe'));
    await t.pumpAndSettle();
    expect(find.text('Tüm Siparişleri Birlikte Öde'), findsOneWidget);
    await shot(t, 'acik-hesaplar');
    await t.tap(find.text('Ödeme Al').first);
    expect(paid, hasLength(1));
    await t.tap(find.text('En eski'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
