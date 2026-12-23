// Yemeksepeti / Migros reviews from the partner app's notification. Synthetic.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/customer_pages.dart';
import 'package:nohut_personel/heard_reviews.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/style.dart' show NohutStyle;
import 'package:nohut_personel/trendyol_live.dart' show mergeLiveReviews;

import 'visual/render_harness.dart';

class _Api extends NohutApi {
  @override
  Future<(int, Json)> work(String method, String path, {Json? body, Map<String, String>? query}) async => (200, <String, dynamic>{
    'total': 2, 'average10': 45, 'reviews': [
      {'platform': 'trendyol_go', 'reviewId': 'a', 'createdAt': '2026-12-01T10:00:00Z', 'average': 50, 'comment': 'Trendyol sözü', 'replyStatus': 'waiting'},
      {'platform': 'yemeksepeti', 'reviewId': 'b', 'createdAt': '2026-12-02T10:00:00Z', 'average': null, 'comment': 'Sepet sözü', 'replyStatus': 'external'},
    ]});
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => messenger.setMockMethodCallHandler(HeardReviews.channel, null));

  setUpAll(loadNohutFonts);

  test('a review is told from other partner notifications', () {
    expect(readReview('Yeni yorum', 'Çok lezzetli, 5 yıldız'), (comment: 'Çok lezzetli, 5 yıldız', average: 50));
    expect(readReview('Yeni bir değerlendirme aldınız', ''), (comment: 'Yeni bir değerlendirme aldınız', average: null));
    expect(readReview('Restoranınız 4,5 puan aldı', 'Sos azdı'), (comment: 'Sos azdı', average: 45));
    expect(readReview('Müşteri A', '3/5 · soğuk geldi, yorum'), (comment: 'Müşteri A\n3/5 · soğuk geldi, yorum', average: 30));
    expect(readReview('Yeni sipariş', '2 ürün · 260 TL · puan kazandırır'), null);
    expect(readReview('Restoranınız kapandı', 'Saat 23:00'), null);
    expect(readReview('', ''), null);
  });

  test('stars in the text', () {
    for (final (text, want) in [('★★★★☆', 40), ('4/5', 40), ('4.5 ★', 45), ('Puan: 2', 20), ('5 stars', 50), ('14 yıldızlı', null),
        ('4/52', null), ('260 TL', null), ('5,5 puan', null), ('', null)]) {
      expect(readStars(text), want, reason: text);
    }
  });

  test('reviews are handed over, others dropped, unsent ones wait', () async {
    final waiting = [
      {'id': 'aa', 'platform': 'yemeksepeti', 'title': 'Yeni yorum', 'text': 'Güzel 5/5', 'at': 1798000000000},
      {'id': 'bb', 'platform': 'yemeksepeti', 'title': 'Yeni sipariş', 'text': '1 ürün', 'at': 1798000000000},
      {'id': 'cc', 'platform': 'migros_yemek', 'title': 'Yeni yorum', 'text': 'Eh', 'at': 1798000001000},
    ];
    final done = <Object?>[], sent = <Map<String, dynamic>>[];
    messenger.setMockMethodCallHandler(HeardReviews.channel, (call) async {
      if (call.method == 'waiting') return jsonEncode(waiting);
      if (call.method == 'done') done.addAll(call.arguments as List);
      return null;
    });
    await HeardReviews(available: true).send((args) async {
      sent.add(args);
      return args['p_platform'] == 'yemeksepeti';
    });
    expect(done, ['aa', 'bb']);
    expect(sent.first, {'p_platform': 'yemeksepeti', 'p_key': 'aa', 'p_comment': 'Güzel 5/5', 'p_average': 50,
      'p_heard_at': '2026-12-23T04:26:40.000Z'});
    expect(sent.length, 2);
  });

  test('offline: nothing is marked as sent', () async {
    var done = 0;
    messenger.setMockMethodCallHandler(HeardReviews.channel, (call) async {
      if (call.method == 'waiting') return jsonEncode([{'id': 'aa', 'platform': 'yemeksepeti', 'title': 'Yeni yorum', 'text': 'x', 'at': 1}]);
      if (call.method == 'done') done++;
      return null;
    });
    await HeardReviews(available: true).send((_) async => throw Exception('offline'));
    expect(done, 0);
  });

  test('heard rows join the POS page without a waiting reply', () {
    final d = mergeLiveReviews({'total': 1, 'waiting': 1, 'average10': 50, 'distribution': {'5': 1}, 'reviews': [
      {'platform': 'trendyol_go', 'reviewId': 'a', 'createdAt': '2026-12-01T10:00:00Z', 'average': 50, 'replyStatus': 'waiting'}]},
      [{'platform': 'yemeksepeti', 'reviewId': 'b', 'createdAt': '2026-12-02T10:00:00Z', 'average': 30, 'comment': 'x', 'replyStatus': 'external'}], null);
    expect((d['total'], d['waiting'], d['average10']), (2, 1, 40));
    expect((d['reviews'] as List).first['platform'], 'yemeksepeti');
  });

  testWidgets('the question comes by itself where Yemeksepeti Partner is installed', (tester) async {
    var status = {'allowed': false, 'partner': true};
    var opened = 0;
    messenger.setMockMethodCallHandler(HeardReviews.channel, (call) async {
      if (call.method == 'status') return status;
      if (call.method == 'open') { opened++; return true; }
      return null;
    });
    Future<void> show(Key key) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [
        HearReviewsCard(key: key, heard: HeardReviews(available: true)), HearReviewsTile(key: ValueKey('t$key'), heard: HeardReviews(available: true))]))));
      await tester.pumpAndSettle();
    }
    await show(const ValueKey(1));
    expect(find.byKey(const ValueKey('heard-card')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('heard-yes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('heard-open')));
    await tester.pumpAndSettle();
    expect(opened, 1);
    status = {'allowed': true, 'partner': true};
    await show(const ValueKey(2));
    expect(find.byKey(const ValueKey('heard-card')), findsNothing);
    expect(find.byKey(const ValueKey('heard-tile')), findsOneWidget);
    status = {'allowed': false, 'partner': false};
    await show(const ValueKey(3));
    expect(find.byKey(const ValueKey('heard-card')), findsNothing);
  });

  testWidgets('Geri Bildirimler: every platform, or one', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ReviewsPage(api: _Api())));
    await tester.pumpAndSettle();
    expect(find.text('Trendyol sözü'), findsOneWidget);
    expect(find.text('Sepet sözü'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review-platform-yemeksepeti')));
    await tester.pumpAndSettle();
    expect(find.text('Trendyol sözü'), findsNothing);
    expect(find.text('Sepet sözü'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('looks right in every language, ${dark ? 'dark' : 'light'}', (tester) async {
      messenger.setMockMethodCallHandler(HeardReviews.channel, (call) async =>
          call.method == 'status' ? {'allowed': false, 'partner': true} : null);
      final b = dark ? Brightness.dark : Brightness.light;
      LangApp app(Widget home) => LangApp(theme: dark ? NohutStyle.darkTheme : NohutStyle.theme, home: home);
      final heard = HeardReviews(available: true);
      await renderScreen(tester, 'heard-card${dark ? '-dark' : ''}', app(Scaffold(body: ListView(padding: const EdgeInsets.all(16),
          children: [HearReviewsCard(heard: heard), HearReviewsTile(heard: heard)]))), brightness: b, size: const Size(412, 460));
      await renderScreen(tester, 'heard-page${dark ? '-dark' : ''}', app(ReviewsPage(key: UniqueKey(), api: _Api())), brightness: b);
    });
  }
}
