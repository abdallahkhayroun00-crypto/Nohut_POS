// The owner's 22 December requests on the phone, with the synthetic
// restaurant: money page, Tüm Siparişler, Genel Bakış, QR Menü, campaigns.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_overview.dart';
import 'package:nohut_personel/main.dart';
import 'package:nohut_personel/manager_main.dart';
import 'package:nohut_personel/menu_qr_page.dart';
import 'package:nohut_personel/money_page.dart';
import 'package:nohut_personel/profile_pages.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/work_page.dart' show WorkFormat;

import '../walkthrough/synthetic_cloud.dart';
import 'render_harness.dart';

Future<void> settle(WidgetTester t, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

final _shot = GlobalKey();

/// Saves the screen as it is now (only with NOHUT_RENDER_DIR).
Future<void> capture(WidgetTester t, String name) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await t.pump(const Duration(milliseconds: 300));
  await t.runAsync(() async {
    final image = await (_shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(loadNohutFonts);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<SyntheticCloud> open(WidgetTester t, String role, Widget Function(SyntheticCloud c, dynamic link) app,
      {double height = 915, Brightness mode = Brightness.light}) async {
    t.view.physicalSize = Size(412, height);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.platformBrightnessTestValue = mode;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    final cloud = SyntheticCloud();
    final link = cloud.link(role)..pollEvery = Duration.zero;
    await t.runAsync(() => link.login('syn-$role', '47302'));
    final child = app(cloud, link);
    await t.pumpWidget(RepaintBoundary(key: _shot, child: child is NohutPersonelApp || child is NohutOwnerApp ? child
        : MaterialApp(key: UniqueKey(), debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme, home: child)));
    await settle(t);
    return cloud;
  }

  test('Net takes each platform cut off, and is unknown without the cut', () {
    Map<String, dynamic> day(Map cuts) => {
      'orders': [
        {'source': 'Masa', 'totalCents': 10000, 'paidCents': 10000, 'closed': true},
        {'source': 'Trendyol Go', 'totalCents': 20000, 'status': 'Delivered'},
      ],
      'totals': {'cuts': cuts, 'monthCents': 5, 'monthNetCents': 4},
    };
    expect(DaySummary.of(day({'Trendyol Go': .35})).net, 23000);
    expect(DaySummary.of(day({})).net, isNull);
    expect(DaySummary.of(day({})).monthNetCents, 4);
    expect(WorkFormat.mondayOf('2026-12-22'), '2026-12-21');
    expect(WorkFormat.mondayOf('2026-12-20'), '2026-12-14');
    expect(minutesText(74), '1 sa 14 dk');
  });

  testWidgets('Yönetici: one Brüt | Net card, Kart | Nakit, Bu Ay opens Tüm Siparişler', (t) async {
    await open(t, 'yonetici', (_, link) => NohutOwnerApp(cloud: link, onSignOut: () {}), height: 3600);
    expect(find.byKey(const ValueKey('overview-total')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview-net')), findsOneWidget);
    expect(find.text('Bugünkü Ciro · Brüt'), findsNothing);
    expect(find.byKey(const ValueKey('overview-card-cash')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview-top-table')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-menu-qr')), findsOneWidget);
    await capture(t, 'dec22-overview');
    await t.tap(find.byKey(const ValueKey('overview-month')));
    await settle(t);
    // 420 paid Masa + 260 Trendyol + 50 part-paid Gel-Al; the cancelled one is out.
    expect(t.widget<Text>(find.byKey(const ValueKey('ledger-gross'))).data, contains('730'));
    expect(t.widget<Text>(find.byKey(const ValueKey('ledger-count'))).data, allOf(contains('3 sipariş'), contains('1 iptal'), contains('130')));
    await capture(t, 'dec22-ledger');
    await t.tap(find.byKey(const ValueKey('ledger-channel-Trendyol Go')));
    await settle(t);
    expect(find.byKey(const ValueKey('ledger-o1')), findsNothing);
  });

  testWidgets('Yönetici: a quiet Nohut POS is named; Ayarlar has only what the phone can change; Yoğunluk from the cloud', (t) async {
    await open(t, 'yonetici', (_, link) => NohutOwnerApp(cloud: link, onSignOut: () {}), height: 1900);
    expect(find.descendant(of: find.byKey(const ValueKey('pos-silent')), matching: find.textContaining('2 saat önce')), findsOneWidget);
    await capture(t, 'tel-yonetici-pos-sessiz');
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Daha Fazla')));
    await settle(t);
    await t.ensureVisible(find.byKey(const ValueKey('owner-nav-settings')));
    await t.tap(find.byKey(const ValueKey('owner-nav-settings')));
    await settle(t);
    expect(find.textContaining('Windows'), findsNothing);
    expect(find.text('Son bilgi: 2 saat önce'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-logout')), findsOneWidget);
    await capture(t, 'tel-yonetici-ayarlar');
    final api = t.widget<OwnerHome>(find.byType(OwnerHome)).api;
    for (final range in ['week', 'last4', 'month']) {
      final d = (await t.runAsync(() => api.request({'operation': 'ownerDemand', 'range': range})))!['demand'] as Map;
      expect(d['orders'], 3);
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('Personel dashboard has the money card and the QR menu', (t) async {
    await open(t, 'personel', (_, link) => NohutPersonelApp(cloud: link, onSignOut: () {}), height: 2000);
    expect(find.byKey(const ValueKey('home-money')), findsOneWidget);
    await capture(t, 'dec22-personel-home');
    await t.tap(find.text('QR Menü'));
    await settle(t);
    expect(find.byKey(const ValueKey('menu-qr')), findsOneWidget);
  });

  testWidgets('Campaigns can be ordered, best sellers first', (t) async {
    final link = (SyntheticCloud()).link('personel');
    final names = await t.runAsync(() async {
      await link.login('syn-personel', '47302');
      final b = await link.staffBootstrap();
      return [for (final p in (b['state'] as Map)['localMenu'] as List) (p as Map)['name']];
    });
    expect(names, contains('Öğrenci Menüsü'));
    expect(names!.first, 'Humus Tabağı');
  });

  for (final mode in Brightness.values) {
    testWidgets('QR Menü and money pages render ${mode.name}', (t) async {
      await open(t, 'personel', (_, _) => const MenuQrPage(), mode: mode);
      await capture(t, 'dec22-qr-${mode.name}');
      await open(t, 'personel', (_, link) => MoneyPage(link: link), height: 1500, mode: mode);
      await capture(t, 'dec22-money-${mode.name}');
    });
  }

  testWidgets('An expense goes to the Yönetici; "Aldım" for salary is sent once', (t) async {
    final cloud = await open(t, 'personel', (_, link) => MoneyPage(link: link), height: 1700);
    await t.tap(find.byKey(const ValueKey('money-expense')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('claim-amount')), '250,50');
    await t.tap(find.byKey(const ValueKey('claim-save')));
    await settle(t);
    expect(find.text('Ne aldığınızı yazın.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('claim-what')), 'Limon');
    await t.enterText(find.byKey(const ValueKey('claim-place')), 'Pazar');
    await t.tap(find.byKey(const ValueKey('claim-save')));
    await settle(t);
    expect(cloud.claims.single, allOf(containsPair('amountCents', 25050), containsPair('kind', 'masraf'), containsPair('place', 'Pazar')));

    await t.tap(find.byKey(const ValueKey('money-got')));
    await settle(t);
    expect(find.text('1275'), findsOneWidget, reason: 'what is left is filled in');
    await t.tap(find.byKey(const ValueKey('received-save')));
    await settle(t);
    expect(find.text('Nakit mi, IBAN mı seçin.'), findsOneWidget);
    await capture(t, 'dec22-received');
    await t.tap(find.text('IBAN / Havale').last);
    await settle(t);
    await t.tap(find.byKey(const ValueKey('received-save')));
    await settle(t);
    expect(cloud.commands.single['p_action'], 'pay_received');
  });

  testWidgets('An advance pressed by both sides uses one command id', (t) async {
    const id = '22222222-2222-4222-8222-222222222202';
    final ids = <Object?>[];
    for (final boss in [true, false]) {
      final cloud = await open(t, boss ? 'yonetici' : 'personel', (_, link) => MoneyPage(key: UniqueKey(), link: link, team: boss), height: 2400);
      final button = find.byKey(ValueKey('claim-${boss ? 'pay' : 'got'}-$id'));
      await t.ensureVisible(button);
      await t.tap(button);
      await settle(t);
      await t.tap(find.byKey(const ValueKey('method-cash')));
      await settle(t);
      expect(cloud.commands.single['p_action'], boss ? 'payroll_payment' : 'pay_received');
      expect(cloud.decided[id], 'paid');
      ids.add(cloud.commands.single['p_request_id']);
    }
    expect(ids, [id, id]);
  });

  testWidgets('Yönetici sees and copies an IBAN', (t) async {
    await open(t, 'yonetici', (_, link) => TeamProfilesPage(link: link));
    expect(find.byKey(const ValueKey('copy-iban-3')), findsOneWidget);
    await capture(t, 'dec22-profiles');
  });
}
