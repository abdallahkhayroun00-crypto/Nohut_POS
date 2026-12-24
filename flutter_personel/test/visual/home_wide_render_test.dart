// The home pages on a computer and on tablets, sideways and upright (owner
// 2026-12-24: "added cards but not fit with tablet and pc"). Synthetic data.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/desk.dart';
import 'package:nohut_personel/main.dart';
import 'package:nohut_personel/manager_main.dart' show NohutOwnerApp;
import 'package:nohut_personel/tr.dart' show Text;

import '../walkthrough/synthetic_cloud.dart';
import 'render_harness.dart';

void main() {
  setUpAll(loadNohutFonts);
  setUp(() => FlutterSecureStorage.setMockInitialValues({'app_lang_asked': '1', 'app_lang': 'tr'}));

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 14; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  const sizes = {'pc': Size(1536, 2800), 'tab': Size(1280, 2800), 'small': Size(1080, 2800), 'upright': Size(800, 4200)};
  for (final role in ['personel', 'yonetici']) {
    for (final MapEntry(key: name, value: size) in sizes.entries) {
      testWidgets('$role home · $name', (t) async {
        final link = SyntheticCloud().link(role)..pollEvery = Duration.zero;
        await t.runAsync(() => link.login('test-$role', '48263'));
        await renderScreen(t, 'wide-$role-$name', role == 'personel' ? NohutPersonelApp(cloud: link) : NohutOwnerApp(cloud: link), size: size, ratio: 1, before: settle);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('cards share two columns, a card without content takes no gap', (t) async {
    Widget box(String k, double h) => SizedBox(key: ValueKey(k), height: h);
    Future<void> show(double width, double third, {TextDirection dir = TextDirection.ltr}) => t.pumpWidget(Directionality(textDirection: dir,
      child: Align(alignment: Alignment.topLeft, child: SizedBox(width: width, child: SingleChildScrollView(child: BalancedCards(gap: 10, columnGap: 20,
        children: [box('a', 100), box('none', 0), box('b', 40), box('c', third), box('d', 200)]))))));
    Offset at(String k) => t.getTopLeft(find.byKey(ValueKey(k)));
    t.view.physicalSize = const Size(1200, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await show(800, 30);
    expect([at('a'), at('b'), at('c'), at('d')], const [Offset(0, 0), Offset(410, 0), Offset(410, 50), Offset(410, 90)]);
    // A little more content keeps every card on its side.
    await show(800, 60);
    expect(at('d'), const Offset(410, 120));
    // A lot more moves it.
    await show(800, 600);
    expect(at('d'), const Offset(0, 110));
    await show(800, 600, dir: TextDirection.rtl);
    expect([at('a').dx, at('b').dx], [410, 0]);
    await show(500, 30);
    expect([at('a'), at('b'), at('c'), at('d')], const [Offset(0, 0), Offset(0, 110), Offset(0, 160), Offset(0, 200)]);
  });

  testWidgets('week card: coming weeks; falafel card: earlier days', (t) async {
    final link = SyntheticCloud().link('personel')..pollEvery = Duration.zero;
    await t.runAsync(() => link.login('test-personel', '48263'));
    await renderScreen(t, 'home-coming-week', NohutPersonelApp(cloud: link), size: const Size(412, 3000), ratio: 1, before: (t) async {
      await settle(t);
      await t.tap(find.byKey(const ValueKey('kitchen-prev')));
      await t.fling(find.byKey(const ValueKey('home-week-swipe')), const Offset(-200, 0), 1200);
      await settle(t);
      expect(find.text('Gelecek hafta'), findsOneWidget);
      // Five days of eleven hours at 150 an hour.
      expect(find.descendant(of: find.byKey(const ValueKey('home-coming-plan')), matching: find.text('5 gün')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('home-coming-pay')), matching: find.text('8.250,00 ₺')), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('kitchen-day'))).data, 'Dün');
      expect(t.widget<Text>(find.byKey(const ValueKey('kitchen-falafel'))).data, '123');
    });
    await t.tap(find.byKey(const ValueKey('home-week-next')));
    await settle(t);
    expect(find.text('Gelecek hafta'), findsNothing);
    await t.fling(find.byKey(const ValueKey('home-week-swipe')), const Offset(200, 0), 1200);
    await settle(t);
    await t.tap(find.byKey(const ValueKey('home-week-prev')));
    await settle(t);
    expect(find.byKey(const ValueKey('home-expected-pay')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('kitchen-next')));
    await settle(t);
    expect(t.widget<Text>(find.byKey(const ValueKey('kitchen-falafel'))).data, '146');
    await t.pumpWidget(const SizedBox());
  });
}
