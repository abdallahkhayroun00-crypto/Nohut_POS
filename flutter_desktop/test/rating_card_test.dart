// Our stars on Genel Bakış, and who wrote a review (owner 2026-12-24).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/rating_card.dart';
import 'package:nohut_falafel_desktop/review_customers.dart';

void main() {
  final now = DateTime.utc(2026, 12, 24, 15);
  Map<String, dynamic> review(int ago, int f, int s, int d) => {'platform': 'trendyol_go', 'reviewId': 'r$ago', 'createdAt': now.subtract(Duration(days: ago)).toIso8601String(),
    'rating': {'average': ((f + s + d) * 10 / 3).round(), 'flavor': f * 10, 'service': s * 10, 'delivery': d * 10}};
  final state = <String, dynamic>{'platformReviews': [review(2, 5, 5, 4), review(9, 3, 3, 3), for (var i = 0; i < 60; i++) review(31 + i * 3, 5, 5, i % 7 == 0 ? 4 : 5)]};

  test('the name comes from the order; in doubt none', () {
    Map<String, dynamic> o(String no, String name, String at, String dish) =>
      {'orderNumber': no, 'orderId': 'x$no', 'customerName': name, 'createdAt': at, 'lines': [{'name': dish}]};
    final who = ReviewCustomers({'trendyolGoOrders': [
      o('1', 'Ayşe W', '2026-12-24T10:00:00Z', 'Humus'), o('2', 'Deniz K', '2026-12-24T10:00:20Z', 'Ayran'),
      o('3', 'Ada B', '2026-12-24T12:00:00Z', 'Ayran'), o('4', 'Can D', '2026-12-24T12:00:30Z', 'Ayran')]});
    expect(who.of({'orderNumber': '1'}), 'Ayşe W');
    expect(who.of({'orderNumber': 'x2'}), 'Deniz K');
    expect(who.of({'orderNumber': '77', 'orderCreatedAt': '2026-12-24T10:00:05Z', 'products': ['Ayran']}), 'Deniz K');
    expect(who.of({'orderNumber': '77', 'orderCreatedAt': '2026-12-24T12:00:10Z', 'products': ['Ayran']}), isNull, reason: 'two orders fit');
    expect(who.of({'orderNumber': '77', 'orderCreatedAt': '2026-12-24T10:00:05Z', 'products': ['Falafel']}), isNull);
    expect(who.of({}), isNull);
  });

  for (final width in [1240.0, 700.0, 380.0]) {
    testWidgets('our stars at $width', (t) async {
      await t.runAsync(() async {
        for (final (f, files) in [(NohutBrand.bodyFont, ['Barlow-Regular', 'Barlow-Bold']), (NohutBrand.headingFont, ['BreeSerif-Regular'])]) {
          final l = FontLoader(f);
          for (final x in files) { l.addFont(rootBundle.load('assets/brand/fonts/$x.ttf')); }
          await l.load();
        }
      });
      t.view.physicalSize = Size(width, 420);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final key = GlobalKey();
      var went = 0;
      await t.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false, theme: ThemeData(fontFamily: NohutBrand.bodyFont),
        home: Scaffold(body: ListView(padding: const EdgeInsets.all(14), children: [RatingCard(trend: ratingTrendOf(state, now), onTap: () => went++),
          const SizedBox(height: 14), const ReviewScores(delivery: 2, packaging: 5, taste: 4)])))));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.descendant(of: find.byKey(const ValueKey('rating-change')), matching: find.byIcon(Icons.arrow_downward_rounded)), findsOneWidget);
      expect(t.widget<Text>(find.byKey(const ValueKey('score-delivery'))).data, '2');
      await t.tap(find.byKey(const ValueKey('rating-card')));
      expect(went, 1);
      final dir = Platform.environment['NOHUT_RENDER_DIR'];
      if (dir != null) {
        await t.runAsync(() async {
          final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          File('$dir/pos-rating-${width.toInt()}.png')..createSync(recursive: true)..writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        });
      }
    });
  }
}
