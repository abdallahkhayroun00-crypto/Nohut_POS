// The PWA in Chrome on a computer (owner 2026-12-22): the real Personel and
// Yönetici apps at desktop sizes, no overflow, screens saved for review.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/desk.dart';
import 'package:nohut_personel/main.dart';
import 'package:nohut_personel/manager_main.dart' show NohutOwnerApp;
import 'package:nohut_personel/tr.dart';

import 'package:nohut_personel/app_main.dart' show PendingApprovalPage;
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/web_sign_in.dart';
import '../walkthrough/synthetic_cloud.dart';
import 'render_harness.dart';

const desk = Size(1440, 860);

void main() {
  setUpAll(loadNohutFonts);
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'app_lang_asked': '1', 'app_lang': 'tr'});
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('Yönetici on a computer', (t) async {
    final link = SyntheticCloud().link('yonetici')..pollEvery = Duration.zero;
    await t.runAsync(() => link.login('test-yonetici', '48263'));
    for (final s in const ['dashboard', 'tables', 'all-orders', 'online', 'staff', 'finance', 'settings']) {
      await renderScreen(t, 'desk-y-$s', NohutOwnerApp(key: ValueKey(s), cloud: link), size: desk, ratio: 1, before: (t) async {
        await settle(t);
        await t.ensureVisible(find.byKey(ValueKey('owner-nav-$s')));
        await settle(t);
        await t.tap(find.byKey(ValueKey('owner-nav-$s')));
        await settle(t);
      });
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Personel on a computer', (t) async {
    final link = SyntheticCloud().link('personel')..pollEvery = Duration.zero;
    await t.runAsync(() => link.login('test-personel', '48263'));
    for (final (i, s) in const ['home', 'tables', 'cart', 'orders', 'more'].indexed) {
      await renderScreen(t, 'desk-p-$s', NohutPersonelApp(key: ValueKey(s), cloud: link), size: desk, ratio: 1, before: (t) async {
        await settle(t);
        await t.tap(find.byKey(ValueKey('side-tab-${const [6, 0, 2, 3, 4][i]}')));
        await settle(t);
      });
    }
    await t.pumpWidget(const SizedBox());
  });

  // Owner 2026-12-22: the menu stays when a page opens, on a computer and on a
  // tablet held sideways; upright it keeps its own layout.
  const screens = {'pc': Size(1536, 864), 'tab': Size(1280, 800), 'small': Size(1024, 768)};
  for (final MapEntry(key: name, value: size) in screens.entries) {
    testWidgets('a page opens beside the menu · $name', (t) async {
      final link = SyntheticCloud().link('personel')..pollEvery = Duration.zero;
      await t.runAsync(() => link.login('test-personel', '48263'));
      for (final s in const ['reservations', 'reviews', 'work-0', 'work-1', 'performance']) {
        await renderScreen(t, 'desk-$name-$s', NohutPersonelApp(key: ValueKey(s), cloud: link), size: size, ratio: 1, before: (t) async {
          await settle(t);
          await t.ensureVisible(find.byKey(ValueKey('side-$s')));
          await t.tap(find.byKey(ValueKey('side-$s')));
          await settle(t);
        });
        final bar = t.widget<DeskSideBar>(find.byType(DeskSideBar));
        expect(bar.selected, s);
        expect(t.getSize(find.byType(DeskSideBar)).width, menuWidth(size.width));
      }
      // From one page to the next, then to a section of the shell.
      await t.tap(find.byKey(const ValueKey('side-reviews')));
      await settle(t);
      expect(t.widget<DeskSideBar>(find.byType(DeskSideBar)).selected, 'reviews');
      await t.tap(find.byKey(const ValueKey('side-tab-0')));
      await settle(t);
      expect(t.widget<DeskSideBar>(find.byType(DeskSideBar)).selected, 'tab-0');
      expect(find.byType(BackButton), findsNothing);
      await renderScreen(t, 'desk-$name-order', NohutPersonelApp(key: const ValueKey('order'), cloud: link), size: size, ratio: 1, before: (t) async {
        await settle(t);
        await t.tap(find.byKey(const ValueKey('side-tab-2')));
        await settle(t);
      });
      await renderScreen(t, 'desk-$name-home', NohutPersonelApp(key: const ValueKey('home'), cloud: link), size: size, ratio: 1, before: settle);
      final boss = SyntheticCloud().link('yonetici')..pollEvery = Duration.zero;
      await t.runAsync(() => boss.login('test-yonetici', '48263'));
      for (final (section, open) in const [('settings', 'settings-requests'), ('finance', 'owner-payroll')]) {
        await renderScreen(t, 'desk-$name-y-$section', NohutOwnerApp(key: ValueKey(section), cloud: boss), size: size, ratio: 1, before: (t) async {
          await settle(t);
          await t.ensureVisible(find.byKey(ValueKey('owner-nav-$section')));
          await t.tap(find.byKey(ValueKey('owner-nav-$section')));
          await settle(t);
          await t.tap(find.byKey(ValueKey(open)));
          await settle(t);
        });
        expect(t.widget<DeskSideBar>(find.byType(DeskSideBar)).selected, section);
      }
      await renderScreen(t, 'desk-$name-y-home', NohutOwnerApp(key: const ValueKey('yh'), cloud: boss), size: size, ratio: 1, before: settle);
      await t.tap(find.byKey(const ValueKey('owner-nav-tables')));
      await settle(t);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('sign-in, a small laptop and an opened page', (t) async {
    const small = Size(1280, 620);
    await renderScreen(t, 'desk-signin', LangApp(theme: NohutStyle.theme, home: WebSignIn(role: 'yonetici', cloud: true, askRole: true, onRole: (_, __) {},
        login: (_, __) async {})), size: desk, ratio: 1, before: settle);
    await renderScreen(t, 'desk-wait', LangApp(theme: NohutStyle.theme, home: PendingApprovalPage(username: 'test-yonetici', role: 'yonetici',
        device: true, codeRequired: true, onCode: (_) async => null, onCancel: () async {})), size: desk, ratio: 1, before: settle);
    final link = SyntheticCloud().link('yonetici')..pollEvery = Duration.zero;
    await t.runAsync(() => link.login('test-yonetici', '48263'));
    await renderScreen(t, 'desk-small-y', NohutOwnerApp(key: const ValueKey('sy'), cloud: link), size: small, ratio: 1, before: settle);
    await renderScreen(t, 'desk-sheet-y', NohutOwnerApp(key: const ValueKey('op'), cloud: link), size: small, ratio: 1, before: (t) async {
      await settle(t);
      // Kept as the element: the orders card itself leaves the lazy list on the way down.
      final page = t.element(find.ancestor(of: find.byKey(const ValueKey('live-orders')), matching: find.byType(Scrollable)).first);
      await t.scrollUntilVisible(find.byKey(const ValueKey('dash-menu-qr')), 200, scrollable: find.byElementPredicate((e) => identical(e, page)));
      await Scrollable.ensureVisible(t.element(find.byKey(const ValueKey('dash-menu-qr'))), alignment: .5);
      await settle(t);
      await t.tap(find.byKey(const ValueKey('dash-menu-qr')));
      await settle(t);
    });
    final staff = SyntheticCloud().link('personel')..pollEvery = Duration.zero;
    await t.runAsync(() => staff.login('test-personel', '48263'));
    await renderScreen(t, 'desk-small-p', NohutPersonelApp(key: const ValueKey('sp'), cloud: staff), size: small, ratio: 1, before: (t) async {
      await settle(t);
      await t.tap(find.byKey(const ValueKey('side-tab-2')));
      await settle(t);
    });
    await t.pumpWidget(const SizedBox());
  });
}
