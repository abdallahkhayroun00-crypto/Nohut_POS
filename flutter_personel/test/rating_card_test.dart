// Our stars on Genel Bakış and the name + three scores on a review (owner
// 2026-12-24).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/rating_trend.dart';
import 'package:nohut_personel/rating_card.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/tr.dart';

import 'visual/render_harness.dart';

void main() {
  setUpAll(loadNohutFonts);
  tearDown(() => appLang.value = AppLang.tr);
  final now = DateTime.utc(2026, 12, 24, 15);
  Map<String, dynamic> r(int ago, int f, int s, int d, [Map<String, dynamic> more = const {}]) => {'platform': 'trendyol_go',
    'createdAt': now.subtract(Duration(days: ago)).toIso8601String(), 'average': ((f + s + d) * 10 / 3).round(),
    'flavor': f * 10, 'service': s * 10, 'delivery': d * 10, ...more};
  final rows = [r(2, 5, 5, 4), r(9, 3, 3, 3), for (var i = 0; i < 60; i++) r(31 + i * 3, 5, 5, i % 7 == 0 ? 4 : 5)];
  Widget host(Widget c) => LangApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
    home: Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [c])));

  for (final (name, lang, width, mode) in [('tr', AppLang.tr, 390.0, Brightness.light), ('ar', AppLang.ar, 390.0, Brightness.light),
    ('fr-320', AppLang.fr, 320.0, Brightness.light), ('dark', AppLang.tr, 390.0, Brightness.dark)]) {
    testWidgets('our stars: $name', (t) async {
      appLang.value = lang;
      await renderScreen(t, 'rating-$name', host(RatingCard(trend: RatingTrend.of(rows, now))), size: Size(width, 380), brightness: mode);
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('rating-now')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('rating-change')), matching: find.byIcon(Icons.arrow_downward_rounded)), findsOneWidget);
    });
    testWidgets('a review: $name', (t) async {
      appLang.value = lang;
      await renderScreen(t, 'review-$name', host(Column(children: [
        ReviewTile(review: r(0, 5, 5, 4, {'customerName': 'Ayşe W', 'orderNumber': '90000000112', 'comment': 'Çok lezzetliydi.', 'products': ['Ayran'], 'replyStatus': 'waiting'}), date: '24.12'),
        ReviewTile(review: const {'platform': 'yemeksepeti', 'comment': 'Güzel', 'replyStatus': 'external'}, date: '23.12')])),
        size: Size(width, 380), brightness: mode);
      expect(t.takeException(), isNull);
      String text(String key) => t.widget<RichText>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(RichText))).text.toPlainText();
      expect([text('score-delivery'), text('score-service'), text('score-flavor')], ['4', '5', '5']);
      expect(find.text('Ayşe W'), findsOneWidget);
    });
  }

  testWidgets('no review yet: no card', (t) async {
    await t.pumpWidget(host(RatingCard(trend: RatingTrend.of(const [], now))));
    expect(find.byKey(const ValueKey('rating-card')), findsNothing);
  });
}
