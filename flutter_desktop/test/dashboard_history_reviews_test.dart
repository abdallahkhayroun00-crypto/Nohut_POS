import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/dashboard_sales.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/platform_net.dart';
import 'package:nohut_falafel_desktop/review_display.dart';

void main() {
  testWidgets('daily weekly monthly history works, next cannot pass current',
      (t) async {
    t.view.physicalSize = const Size(1540, 1040);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DashboardSales(
            state: emptyPosState(),
            businessDay: '2026-11-19',
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.textContaining('19.11.2026'), findsWidgets);
    final next = find.byKey(const ValueKey('chart-next-period'));
    final previous = find.byKey(const ValueKey('chart-previous-period'));
    expect(t.widget<IconButton>(next).onPressed, isNull);
    await t.tap(previous);
    await t.pumpAndSettle();
    expect(find.textContaining('18.11.2026'), findsWidgets);
    expect(t.widget<IconButton>(next).onPressed, isNotNull);
    await t.tap(next);
    await t.pumpAndSettle();
    await t.tap(find.text('Haftalık').last);
    await t.pumpAndSettle();
    expect(find.textContaining('16.11 – 22.11'), findsWidgets);
    await t.tap(previous);
    await t.pumpAndSettle();
    expect(find.textContaining('09.11 – 15.11'), findsWidgets);
    await t.tap(find.text('Aylık').last);
    await t.pumpAndSettle();
    expect(find.textContaining('Kasım 2026'), findsWidgets);
    await t.tap(previous);
    await t.pumpAndSettle();
    expect(find.textContaining('Ekim 2026'), findsWidgets);
  });

  testWidgets('manual platform revenue replaces API across all chart periods', (t) async {
    t.view.physicalSize = const Size(1540, 1040);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final state = emptyPosState();
    const day = '2026-12-06';
    final now = DateTime.utc(2026, 12, 6, 12);
    state['trendyolGoOrders'] = [
      {'status':'Delivered','createdAt':'2026-12-06T10:00:00Z','totalCents':9000},
    ];
    saveManualDailyPlatformSale(state, source:'Trendyol Go',day:day,
        grossCents:10000,orderCount:1,now:now);
    saveManualDailyPlatformSale(state, source:'Migros Yemek',day:day,
        grossCents:20000,orderCount:2,now:now);
    saveManualDailyPlatformSale(state, source:'Yemeksepeti',day:day,
        grossCents:30000,now:now);
    saveManualDailyPlatformSale(state, source:'Migros Yemek',day:'2026-12-05',
        grossCents:40000,orderCount:4,now:now);
    await t.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(
      child:DashboardSales(state:state,businessDay:day,showSummary:false)))));
    await t.pumpAndSettle();
    String? total() => t.widget<Text>(find.byKey(const ValueKey('chart-selected-total'))).data;
    expect(total(),formatTry(60000),reason:'manual does not add to API order');
    expect(find.text('Saat yok'),findsOneWidget);
    await t.tap(find.text('Sipariş Adedi'));
    await t.pumpAndSettle();
    expect(total(),'En az 3 sipariş');
    await t.tap(find.text('Tutar'));
    await t.tap(find.text('Haftalık'));
    await t.pumpAndSettle();
    expect(total(),formatTry(100000));
    await t.tap(find.text('Aylık'));
    await t.pumpAndSettle();
    expect(total(),formatTry(100000));
    await t.tap(find.widgetWithText(FilterChip,'Trendyol Go'));
    await t.pumpAndSettle();
    expect(total(),formatTry(90000));
  });

  test('Trendyol review payload only reveals identity when supplied', () {
    final known = <String, dynamic>{
      'reviewId': 'r-1',
      'createdDate': 1795057200000,
      'orderParentId': 1581566890,
      'products': [
        {'name': 'Falafel Dürüm'},
        {'name': 'Ayran'},
      ],
    };
    expect(reviewCustomerName(known), isNull);
    expect(reviewProductNames(known), ['Falafel Dürüm', 'Ayran']);
    expect(reviewCustomerName({...known, 'reviewerName': 'Ayşe'}),
        'Ayşe');
    expect(reviewDate(known['createdDate']), isNotNull);
  });

  test('reviews sort newest first using numeric or ISO dates', () {
    final rows = sortReviewsByDate([
      {'reviewId': 'old', 'createdDate': 1600000000000},
      {'reviewId': 'new', 'createdDate': '2026-11-18T12:00:00Z'},
      {'reviewId': 'unknown'},
    ]);
    expect(rows.map((e) => e['reviewId']), ['new', 'old', 'unknown']);
    final reversed = sortReviewsByDate(rows, newestFirst: false);
    expect(reversed.map((e) => e['reviewId']), ['old', 'new', 'unknown']);
  });
}
