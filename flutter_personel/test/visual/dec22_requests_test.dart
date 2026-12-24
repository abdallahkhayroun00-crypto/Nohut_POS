// The owner's 22 December requests on the phone, with the synthetic
// restaurant: money page, Tüm Siparişler, Genel Bakış, QR Menü, campaigns.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_overview.dart';
import 'package:nohut_personel/home.dart' show StaffHome;
import 'package:nohut_personel/main.dart';
import 'package:nohut_personel/manager_main.dart';
import 'package:nohut_personel/menu_qr_page.dart';
import 'package:nohut_personel/money_page.dart';
import 'package:nohut_personel/pos_api.dart' show money;
import 'package:nohut_personel/profile_pages.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/work_page.dart' show WorkFormat, WorkPage;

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
Future<void> capture(WidgetTester t, String name) => inEveryLanguage(t, (suffix) => _save(t, '$name$suffix'));

Future<void> _save(WidgetTester t, String name) async {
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
        : LangApp(key: UniqueKey(), debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme, home: child)));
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
    await t.ensureVisible(find.text('QR Menü'));
    await settle(t);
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

  for (final role in ['personel', 'yonetici']) {
    testWidgets('$role: one subject at a time, sorted by month (owner 2026-12-24)', (t) async {
      final boss = role == 'yonetici', big = (WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('money-balance-total'))).data;
      Map<String, dynamic> buy(String id, String on, int cents, String what, String state, {String? of}) => {'id': id, 'employeeId': 3, 'name': 'Test Personel', 'kind': 'masraf',
        'date': on, 'amountCents': cents, 'what': what, 'place': 'A101', 'state': state, 'method': 'Nakit', 'decidedAt': '2026-12-07T10:00:00Z', 'partOf': of, 'byPerson': !boss};
      await open(t, role, (c, link) {
        c.claims.addAll([buy('p1', '2026-12-05', 20000, 'Yoğurt', 'paid'), buy('p2', '2026-12-05', 14500, 'Yoğurt', 'paid', of: 'p1'),
          buy('p3', '2026-11-28', 9900, 'Ekmek', 'paid'), {...buy('p4', '2026-12-03', 5000, 'Limon', 'open'), 'employeeId': 4, 'name': 'Örnek Kişi'}]);
        return MoneyPage(link: link, team: boss);
      }, height: 1300);
      expect(find.byKey(const ValueKey('claim-p2')), findsNothing, reason: 'a part is a line of its purchase');
      expect(find.descendant(of: find.byKey(const ValueKey('claim-p1')), matching: find.text(money(34500))), findsOneWidget);
      if (boss) {
        await t.tap(find.byKey(const ValueKey('money-person-4')));
        await settle(t);
        expect(find.byKey(const ValueKey('claim-p1')), findsNothing);
        expect(find.byKey(const ValueKey('claim-p4')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('money-person-null')));
        await settle(t);
      }
      expect(find.byKey(const ValueKey('money-panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('claim-22222222-2222-4222-8222-222222222201')), findsOneWidget);
      expect(find.byKey(const ValueKey('received-a1')), findsNothing, reason: 'advances have their own tab');
      expect(big(t), isNot('—'));
      await capture(t, 'dec24-money-$role-shop');
      await t.tap(find.byKey(const ValueKey('money-tab-advance')));
      await settle(t);
      expect(find.byKey(const ValueKey('received-a1')), findsOneWidget);
      expect(find.byKey(const ValueKey('claim-22222222-2222-4222-8222-222222222201')), findsNothing);
      await capture(t, 'dec24-money-$role-advance');
      await t.tap(find.byKey(const ValueKey('money-tab-pay')));
      await settle(t);
      expect(find.byKey(const ValueKey('money-balance')), findsOneWidget);
      await capture(t, 'dec24-money-$role-pay');
      expect(t.takeException(), isNull);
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
    await t.ensureVisible(find.byKey(const ValueKey('claim-shop-Diğer')));
    await t.tap(find.byKey(const ValueKey('claim-shop-Diğer')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('claim-place')), 'Pazar');
    await capture(t, 'dec22-dukkan-icin');
    await t.tap(find.byKey(const ValueKey('claim-save')));
    await settle(t);
    expect(cloud.claims.single, allOf(containsPair('amountCents', 25050), containsPair('kind', 'masraf'), containsPair('place', 'Pazar')));

    await t.tap(find.byKey(const ValueKey('money-got')));
    await settle(t);
    expect(find.text('375'), findsOneWidget, reason: 'what is left is filled in');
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

  testWidgets('The same advance twice asks first (owner 2026-12-23)', (t) async {
    final cloud = await open(t, 'personel', (_, link) => MoneyPage(link: link), height: 2000);
    await t.tap(find.byKey(const ValueKey('money-got-advance')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('received-amount')), '1000');
    await t.tap(find.text('Nakit').last);
    await t.tap(find.text('Dün').last);
    await settle(t);
    await t.tap(find.byKey(const ValueKey('received-save')));
    await settle(t);
    expect(find.text('Bu kayıt zaten var'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('received-twice-no')));
    await settle(t);
    expect(cloud.commands, isEmpty);
  });

  testWidgets('A part of one purchase is received; the rest stays open (owner 2026-12-23)', (t) async {
    const id = '22222222-2222-4222-8222-222222222201';
    final cloud = await open(t, 'personel', (_, link) => MoneyPage(link: link), height: 2000);
    expect(find.byKey(const ValueKey('claim-part-22222222-2222-4222-8222-222222222202')), findsNothing, reason: 'an advance goes to Maaş whole');
    await t.tap(find.byKey(const ValueKey('claim-part-$id')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('part-amount')), '345');
    await t.tap(find.byKey(const ValueKey('part-save')));
    await settle(t);
    expect(find.textContaining('az olmalı'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('part-amount')), '100');
    await t.tap(find.descendant(of: find.byKey(const ValueKey('part-method')), matching: find.text('Nakit')));
    await settle(t);
    expect(find.text('Bundan sonra kalan 245,00 ₺'), findsOneWidget);
    await capture(t, 'dec23-part');
    await t.tap(find.byKey(const ValueKey('part-save')));
    await settle(t);
    expect(cloud.parts.single, allOf(containsPair('p_amount', 10000), containsPair('p_expected', 34500), containsPair('p_method', 'Nakit')));
    expect(find.text('Toplam 345,00 ₺ · Alınan 100,00 ₺'), findsOneWidget);
    // Owner 2026-12-24: one purchase, one card; the part is a line on it.
    final part = '${cloud.parts.single['p_part_id']}';
    expect(find.byKey(ValueKey('claim-$part')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('claim-$id')), matching: find.text('100,00 ₺ · Nakit')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('claim-$id')), matching: find.text('245,00 ₺')), findsOneWidget);
    expect(find.byKey(ValueKey('claim-reopen-$part')), findsOneWidget);
    await capture(t, 'dec23-part-done');
    expect(t.takeException(), isNull);
  });

  testWidgets('Salary: what is left per week, and only a part of it received', (t) async {
    final cloud = await open(t, 'personel', (_, link) => MoneyPage(link: link), height: 2000);
    expect(find.byKey(const ValueKey('money-balance-total')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('money-tab-pay')));
    await settle(t);
    await capture(t, 'dec22-kalan-maas');
    final week = WorkFormat.addDays(WorkFormat.mondayOf(cloud.day()), -7);
    await t.tap(find.byKey(ValueKey('balance-part-$week')));
    await settle(t);
    final field = find.byKey(const ValueKey('received-amount'));
    expect(t.widget<TextField>(field).controller!.text, '');
    await t.enterText(field, '375');
    await t.tap(find.text('IBAN / Havale').last);
    await settle(t);
    await t.tap(find.byKey(const ValueKey('received-save')));
    await settle(t);
    expect(find.textContaining('Kısmi tutar kalandan'), findsOneWidget);
    await t.enterText(field, '300');
    await settle(t);
    expect(t.widget<Text>(find.byKey(const ValueKey('received-after'))).data, contains('75,00'));
    await capture(t, 'dec22-kismi-aldim');
    await t.tap(find.byKey(const ValueKey('received-save')));
    await settle(t);
    expect(cloud.commands.single['p_payload'], allOf(containsPair('amountCents', 30000), containsPair('weekStart', week), containsPair('kind', 'Ödeme')));
    expect(t.takeException(), isNull);
  });

  testWidgets('Avans ve alacak: a shop from the list, every row corrected, "Geri Al" undone, no "Avans iste"', (t) async {
    const id = '22222222-2222-4222-8222-222222222201';
    final cloud = await open(t, 'personel', (_, link) => MoneyPage(link: link), height: 2600);
    expect(find.textContaining('Avans iste'), findsNothing);
    await capture(t, 'dec22-avans-alacak');
    await t.tap(find.byKey(const ValueKey('claim-edit-$id')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('claim-amount')), '122,50');
    await t.tap(find.byKey(const ValueKey('claim-shop-Hakmar')));
    await t.tap(find.byKey(const ValueKey('day-yesterday')));
    await settle(t);
    await capture(t, 'dec22-kayit-duzelt');
    await t.tap(find.byKey(const ValueKey('claim-save')));
    await settle(t);
    expect(cloud.edits[id], allOf(containsPair('amountCents', 12250), containsPair('place', 'Hakmar'), containsPair('date', cloud.day(-1))));
    await t.tap(find.byKey(const ValueKey('claim-cancel-$id')));
    await settle(t);
    if (find.text('Geri al').evaluate().isNotEmpty) { await t.tap(find.text('Geri al').last); await settle(t); }
    expect(cloud.decided[id], 'cancelled');
  });

  testWidgets('A row taken back by mistake comes back; an advance is corrected', (t) async {
    const id = '22222222-2222-4222-8222-222222222201';
    late SyntheticCloud cloud;
    cloud = await open(t, 'personel', (c, link) { c.decided[id] = 'cancelled'; return MoneyPage(link: link); }, height: 2600);
    expect(find.byKey(const ValueKey('claim-reopen-$id')), findsNothing, reason: 'folded away');
    await t.tap(find.byKey(const ValueKey('money-gone')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('claim-reopen-$id')));
    await settle(t);
    expect(cloud.edits[id]!['state'], 'open');
    await t.tap(find.byKey(const ValueKey('money-tab-advance')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('received-a1')));
    await settle(t);
    await t.enterText(find.byKey(const ValueKey('received-amount')), '900');
    await t.tap(find.byKey(const ValueKey('received-save')));
    await settle(t);
    expect(cloud.commands.single['p_payload'], allOf(containsPair('replaces', 'a1'), containsPair('amountCents', 90000), containsPair('kind', 'Avans')));
    expect(t.takeException(), isNull);
  });

  testWidgets('Yönetici dashboard: who, what, where, when and how much', (t) async {
    await open(t, 'yonetici', (_, link) => Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: Column(children: [MoneyCard(link: link, team: true)]))));
    expect(find.text('Test Personel · Domates ve limon'), findsOneWidget);
    expect(find.textContaining('Pazar'), findsOneWidget);
    expect(find.text('Test Personel · Avans'), findsOneWidget, reason: 'asked for');
    await capture(t, 'dec22-yonetici-avans-karti');
  });

  test('an advance is closed once the wage of its week is paid', () {
    final p = <String, dynamic>{'kind': 'Avans', 'weekStart': '2026-12-14', 'amountCents': 10000};
    final paid = {'earnedCents': 90000, 'paidCents': 90000, 'remainingCents': 0, 'overpaidCents': 0};
    expect(advanceClosed(p, paid, '2026-12-24'), isTrue);
    expect(advanceClosed(p, paid, '2026-12-20'), isFalse, reason: 'the week still runs');
    expect(advanceClosed(p, {...paid, 'remainingCents': 5000}, '2026-12-24'), isFalse);
    expect(advanceClosed(p, {...paid, 'remainingCents': 5000}, '2026-12-24', waiting: 5000), isTrue, reason: 'the rest waits for Nohut POS');
    expect(advanceClosed(p, {...paid, 'overpaidCents': 5000}, '2026-12-24'), isFalse, reason: 'more advance than wage');
    expect(advanceClosed(p, {'earnedCents': 0, 'remainingCents': 0}, '2026-12-24'), isFalse);
    expect(advanceClosed(p, null, '2026-12-24'), isFalse, reason: 'not known');
  });

  testWidgets('Avans card: four periods by tap and swipe', (t) async {
    await open(t, 'personel', (_, link) => Scaffold(body: Padding(padding: const EdgeInsets.all(16), child: Column(children: [MoneyCard(link: link)]))));
    await capture(t, 'dec24-avans-hafta');
    await t.tap(find.byKey(const ValueKey('money-period-0')));
    await settle(t);
    await t.drag(find.byKey(const ValueKey('money-pages')), const Offset(-300, 0));
    await settle(t);
    await t.drag(find.byKey(const ValueKey('money-pages')), const Offset(-300, 0));
    await settle(t);
    await t.drag(find.byKey(const ValueKey('money-pages')), const Offset(-300, 0));
    await settle(t);
    await capture(t, 'dec24-avans-ay');
    expect(find.byKey(const ValueKey('money-pages')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Sipariş: Özel Ürün, and Gel-Al asks for an open account', (t) async {
    final cloud = await open(t, 'personel', (c, link) => NohutPersonelApp(cloud: link, onSignOut: () {}), height: 1400);
    expect(find.byType(MyPhoto), findsOneWidget, reason: 'the photo, not a letter, at the top');
    // Clear of the bottom bar, which covers the edge of the page.
    await Scrollable.ensureVisible(t.element(find.text('Sipariş Al')), alignment: .5);
    await settle(t);
    await t.tap(find.text('Sipariş Al'));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('custom-product')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('custom-save')));
    await settle(t);
    expect(find.text('Ürünün adını yazın.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('custom-name')), 'Özel tabak');
    await t.enterText(find.byKey(const ValueKey('custom-price')), '120,50');
    await t.tap(find.byKey(const ValueKey('custom-plus')));
    await settle(t);
    await capture(t, 'dec22-ozel-urun');
    await t.tap(find.byKey(const ValueKey('custom-save')));
    await settle(t);
    await capture(t, 'dec22-urunler');
    ScaffoldMessenger.of(t.element(find.byType(StaffHome))).clearSnackBars();
    await settle(t);
    await t.tap(find.byKey(const ValueKey('go-cart')));
    await settle(t);
    expect(find.textContaining('Özel tabak'), findsWidgets);
    await t.tap(find.text('Gel-Al').last);
    await settle(t);
    await t.ensureVisible(find.text('Siparişi Gönder'));
    await t.tap(find.text('Siparişi Gönder'));
    await settle(t);
    expect(find.text('Açık hesaba eklensin mi?'), findsOneWidget);
    expect(cloud.commands, isEmpty);
    await capture(t, 'dec22-gelal-hesap');
    await t.tap(find.text('Örnek Esnaf').last);
    await settle(t, 14);
    final sent = cloud.commands.single['p_payload'] as Map;
    expect(sent['customer'], containsPair('accountOrderId', 42));
    expect((sent['lines'] as List).single, allOf(containsPair('customItem', true), containsPair('unitPriceCents', 12050), containsPair('qty', 2)));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Mesai Ekle does not cover the weekly send button', (t) async {
    await open(t, 'personel', (_, link) => NohutPersonelApp(cloud: link, onSignOut: () {}), height: 760);
    final api = t.widget<StaffHome>(find.byType(StaffHome)).controller.api;
    await t.pumpWidget(RepaintBoundary(key: _shot, child: LangApp(key: UniqueKey(), debugShowCheckedModeBanner: false,
        theme: NohutStyle.theme, home: WorkPage(api: api))));
    await settle(t);
    final send = find.byKey(const ValueKey('week-send'));
    await t.scrollUntilVisible(send, 200, scrollable: find.byType(Scrollable).last);
    await settle(t);
    await capture(t, 'dec22-mesai');
    expect(t.getRect(send).overlaps(t.getRect(find.byKey(const ValueKey('add-work')))), isFalse);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('An advance pressed by both sides uses one command id', (t) async {
    const id = '22222222-2222-4222-8222-222222222202';
    final ids = <Object?>[];
    for (final boss in [true, false]) {
      final cloud = await open(t, boss ? 'yonetici' : 'personel', (_, link) => MoneyPage(key: UniqueKey(), link: link, team: boss), height: 2400);
      final button = find.byKey(ValueKey('claim-${boss ? 'pay' : 'got'}-$id'));
      await t.tap(find.byKey(const ValueKey('money-tab-advance')));
      await settle(t);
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
