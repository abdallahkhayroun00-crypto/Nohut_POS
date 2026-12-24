// Yönetici Market Fiyat Takibi + Google İşletme Profili from the cloud
// projections (synthetic data).
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/manager_main.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart';

import 'render_harness.dart';
import 'screens_render_test.dart' show FakeOwnerApi;

class _CloudOwner extends FakeOwnerApi {
  final replies = <Json>[];
  @override
  bool get cloudMode => true;
  @override
  String? get sessionUser => 'test-yonetici';
  @override
  Future<Json> request(Json payload) async => switch (payload['operation']) {
    'ownerMarket' => {'ok': true, 'connected': true, 'updatedAt': '2026-12-21T16:40:00Z', 'items': [
      {'key': 'nohut', 'title': 'Nohut 1 kg', 'market': 'Synthetic Market', 'unit': '1 kg',
        'priceCents': 8950, 'previousPriceCents': 7990, 'lastCheckedAt': '2026-12-21T16:30:00Z'},
      {'key': 'yag', 'title': 'Ayçiçek Yağı 5 L', 'market': 'Synthetic Market', 'unit': '5 L',
        'priceCents': 31900, 'previousPriceCents': 33900, 'lastCheckedAt': '2026-12-21T16:30:00Z'},
      {'key': 'tahin', 'title': 'Tahin 935 g', 'market': 'Örnek Market', 'unit': '935 g',
        'priceCents': 21450, 'previousPriceCents': 21450, 'lastCheckedAt': '2026-12-21T16:31:00Z'},
    ]},
    'ownerGoogle' => {'ok': true, 'connected': true, 'canReply': true, 'updatedAt': '2026-12-21T16:42:00Z',
      'profile': {'title': 'Örnek Falafel'}, 'averageRating': 4.7, 'totalReviewCount': 128, 'reviews': [
        {'reviewId': 'r1', 'starRating': 'FIVE', 'comment': 'Falafel çok taze, humus harika.', 'createTime': '2026-12-20T18:10:00Z',
          'reviewReply': {'comment': 'Teşekkür ederiz, yine bekleriz!'}},
        {'reviewId': 'r2', 'starRating': 'THREE', 'comment': 'Lezzetli ama paket biraz geç geldi.', 'createTime': '2026-12-21T12:05:00Z'},
      ]},
    'ownerPlatformReviews' => {'ok': true, 'connected': true, 'updatedAt': '2026-12-21T16:45:00Z',
      'total': 3, 'average10': 43, 'unread': 1, 'waiting': 1, 'distribution': {'5': 2, '4': 0, '3': 1, '2': 0, '1': 0},
      'reviews': [
        {'platform': 'trendyol_go', 'reviewId': 't1', 'createdAt': '2026-12-21T13:20:00Z', 'average': 48, 'flavor': 50,
          'service': 50, 'delivery': 45, 'comment': 'Dürüm sıcak geldi, çok lezzetli.', 'products': ['Falafel Dürüm', 'Ayran'],
          'replyStatus': 'answered', 'replyText': 'Afiyet olsun!'},
        {'platform': 'trendyol_go', 'reviewId': 't2', 'createdAt': '2026-12-21T11:05:00Z', 'average': 30, 'flavor': 40,
          'service': 30, 'delivery': 20, 'comment': 'Kurye biraz geç kaldı.', 'products': ['Humus Tabağı'], 'replyStatus': 'waiting'},
      ]},
    'ownerGoogleReply' => () { replies.add(payload); return <String, dynamic>{'status': 'accepted', 'queued': true}; }(),
    _ => super.request(payload),
  };
}

Future<void> open(WidgetTester t, String key) async {
  await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Daha Fazla')));
  await t.pumpAndSettle();
  await t.ensureVisible(find.byKey(ValueKey('owner-nav-$key')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(ValueKey('owner-nav-$key')));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await loadNohutFonts();
  });
  for (final mode in Brightness.values) {
    final m = mode.name;
    testWidgets('cloud Market Fiyat $m', (t) async {
      final api = _CloudOwner();
      await renderScreen(t, 'owner-market-cloud-$m', LangApp(debugShowCheckedModeBanner: false,
          theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
          home: OwnerHome(controller: PersonelController(api, StaffNotifications()), api: api, onUnpair: () {})),
          brightness: mode, before: (t) => open(t, 'market-prices'));
      expect(find.byKey(const ValueKey('market-item-nohut')), findsOneWidget);
      expect(find.text('%12.0'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('cloud Geri Bildirimler $m', (t) async {
      final api = _CloudOwner();
      await renderScreen(t, 'owner-reviews-cloud-$m', LangApp(debugShowCheckedModeBanner: false,
          theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
          home: OwnerHome(controller: PersonelController(api, StaffNotifications()), api: api, onUnpair: () {})),
          size: const Size(412, 1500), brightness: mode, before: (t) async {
            await open(t, 'reviews');
            await t.scrollUntilVisible(find.byKey(const ValueKey('tgo-review-summary')), 300,
                scrollable: find.byType(Scrollable).first);
            await t.pumpAndSettle();
          });
      expect(find.text('4.3'), findsOneWidget, reason: '43 tenths = 4.3 of 5');
      for (final (key, stars) in const [('delivery', '2'), ('service', '3'), ('flavor', '4')]) {
        expect(find.descendant(of: find.byKey(ValueKey('score-$key')), matching: find.text(stars, findRichText: true)), findsOneWidget, reason: key);
      }
      expect(find.text('Yanıtınız: Afiyet olsun!'), findsOneWidget);
      expect(find.text('Yanıt bekliyor'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
    testWidgets('cloud Google $m', (t) async {
      final api = _CloudOwner();
      await renderScreen(t, 'owner-google-cloud-$m', LangApp(debugShowCheckedModeBanner: false,
          theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
          home: OwnerHome(controller: PersonelController(api, StaffNotifications()), api: api, onUnpair: () {})),
          brightness: mode, before: (t) => open(t, 'google'));
      expect(find.byKey(const ValueKey('google-summary')), findsOneWidget);
      expect(find.text('Yanıtınız: Teşekkür ederiz, yine bekleriz!'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }
}
