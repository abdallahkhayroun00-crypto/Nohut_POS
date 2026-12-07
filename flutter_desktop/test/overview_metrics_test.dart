import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/overview_panel.dart';
import 'package:nohut_falafel_desktop/online_orders.dart';
import 'package:nohut_falafel_desktop/overview_metrics.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/platform_net.dart';
import 'package:nohut_falafel_desktop/sync_field_registry.dart';

// 2026-11-20 is the business day; Istanbul is UTC+3.
String at(String day, int hour, [int minute = 0]) =>
    DateTime.utc(
      int.parse(day.substring(0, 4)),
      int.parse(day.substring(5, 7)),
      int.parse(day.substring(8, 10)),
      hour - 3,
      minute,
    ).toIso8601String();

Json order(
  int id,
  String source,
  String createdAt,
  List<(String, int, int)> lines, {
  bool closed = true,
  bool cancelled = false,
  List<Json> payments = const [],
}) => {
  'id': id,
  'source': source,
  'createdAt': createdAt,
  'closed': closed,
  'cancelled': cancelled,
  'batches': [
    {
      'id': 1,
      'staff': 'Elif',
      'createdAt': createdAt,
      'lines': [
        for (final (name, price, qty) in lines)
          {'productId': 0, 'name': name, 'price': price, 'qty': qty},
      ],
    },
  ],
  'payments': payments,
};

Json pay(String method, int tl, String stamp) =>
    {'method': method, 'amount': tl, 'createdAt': stamp};

void main() {
  const day = '2026-11-20';
  Json state() {
    final s = emptyPosState();
    s['orders'] = [
      order(1, 'Masa', at(day, 10), [('Falafel Dürüm', 160, 2)],
          payments: [pay('Nakit', 320, at(day, 10, 30))]),
      order(2, 'Gel-Al', at(day, 13), [('Humus', 110, 1), ('Ayran', 35, 2)],
          payments: [pay('Kart', 180, at(day, 13, 10))]),
      order(3, 'Masa', at(day, 13, 20), [('Falafel Dürüm', 160, 1)],
          closed: false),
      order(4, 'Masa', at(day, 12), [('Çay', 20, 3)], cancelled: true),
      order(5, 'Masa', at('2026-11-19', 11), [('Falafel Tabağı', 240, 1)]),
      order(6, 'Masa', at('2026-11-19', 18), [('Humus', 110, 4)]),
    ];
    s['trendyolGoOrders'] = [
      {'status': 'Delivered', 'createdAt': at(day, 12), 'totalCents': 50000},
      {'status': 'Created', 'createdAt': at(day, 14), 'totalCents': 9000},
      {'status': 'Delivered', 'testPackage': true,
       'createdAt': at(day, 12), 'totalCents': 99900},
    ];
    s['cashBook'] = {
      'sessions': [
        {'id': 1, 'openedAt': at(day, 9), 'openingCents': 20000,
         'closedAt': null},
      ],
      'movements': [],
      'next': 2,
    };
    return s;
  }

  test('day sales count local totals and delivered platform orders only', () {
    final today = daySales(state(), day);
    expect(today.revenueCents, 32000 + 18000 + 16000 + 50000);
    expect(today.orders, 4);
    expect(today.channelCents['Masa'], 48000);
    expect(today.channelCents['Gel-Al'], 18000);
    expect(today.channelCents['Trendyol Go'], 50000);
    expect(today.averageCents, 29000);
  });

  test('unpaid Gel-Al contributes nothing until actual collection date', () {
    final s = emptyPosState();
    final pickup = order(1, 'Gel-Al', at(day, 21), [('Test', 300, 1)],
        closed: false, payments: <Json>[]);
    s['orders'] = [pickup];
    expect(daySales(s, day).channelCents['Gel-Al'], 0);
    expect(daySales(s, day).orders, 1);
    expect(daySales(s, day).localAverageCents, 30000);
    final payments = pickup['payments'] as List;
    payments.add(pay('Nakit', 100, at('2026-11-21', 0, 5)));
    expect(daySales(s, day).revenueCents, 0);
    expect(daySales(s, '2026-11-21').revenueCents, 10000);
    expect(daySales(s, '2026-11-21').orders, 0);
    expect(daySales(s, '2026-11-21', untilMinute: 5).revenueCents, 0);
    payments.add(pay('Kart', 200, at('2026-11-22', 14)));
    expect(daySales(s, '2026-11-22').revenueCents, 20000);
    expect(daySales(s, '2026-11-21').revenueCents, 10000);
    final last = payments.last as Map;
    last['refunds'] = [{'amount': 50, 'createdAt': at('2026-11-23', 9)}];
    final refundDay = daySales(s, '2026-11-23');
    expect(refundDay.revenueCents, 0);
    expect(refundDay.gelAlRefundCents, 5000);
    expect(refundDay.estimatedNetRevenueCents, -5000);
    expect(daySales(s, '2026-11-22').estimatedNetRevenueCents, 20000);
  });

  test('local and all-channel average and revenue use Finans deductions', () {
    final s=state();
    s['settings']={'platformDeductionRates':{'Trendyol Go':38.4}};
    final sales=daySales(s,day);
    expect(sales.localRevenueCents,66000);
    expect(sales.localOrders,3);
    expect(sales.localAverageCents,22000);
    expect(sales.onlineGrossCents,50000);
    expect(sales.onlineDeductionCents,19200);
    expect(sales.estimatedOnlineNetCents,30800);
    expect(sales.estimatedNetRevenueCents,96800);
    expect(sales.averageCents,29000);
    expect(sales.estimatedNetAverageCents,24200);
    final early=daySales(s,day,untilMinute:12*60);
    expect(early.estimatedNetRevenueCents,32000);
    expect(early.onlineDeductionCents,0);
  });

  testWidgets('overview headlines show net rather than gross and never invent missing net',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = state();
    Future<void> showOverview() => tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: OverviewPanel(
        state: s, businessDay: day, onNavigate: (_) {},
        now: DateTime.parse(at(day, 15)),
      ))),
    ));
    String headline(String label) => tester.widget<Text>(
      find.byKey(ValueKey('overview-kpi-$label'))).data!;
    s['settings'] = {'platformDeductionRates': {'Trendyol Go': 38.4}};
    await showOverview();
    expect(headline('Bugünkü Net Ciro · Tahmini'), formatTry(96800));
    expect(headline('Net Ortalama Sepet · Tahmini'), formatTry(24200));
    final rate = find.byKey(const ValueKey('overview-rate-Trendyol Go'));
    expect(tester.widget<Text>(rate).data, '%38,4');
    final first = find.byKey(const ValueKey('overview-kpi-Bugünkü Net Ciro · Tahmini'));
    final second = find.byKey(const ValueKey('overview-kpi-Sipariş'));
    expect(tester.getTopLeft(first).dy, closeTo(tester.getTopLeft(second).dy, 1));

    expect(tester.widget<Text>(find.byKey(const ValueKey('overview-total-gross'))).data,
      formatTry(116000));
    s['settings'] = {'platformDeductionRates': {}};
    await showOverview();
    expect(headline('Bugünkü Net Ciro · Tahmini'), '—');
    expect(headline('Net Ortalama Sepet · Tahmini'), '—');
    expect(tester.widget<Text>(rate).data, 'Belirtilmedi');
  });

  testWidgets('manual platform totals preserve local deltas and independent daily cards',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = state();
    final now = DateTime.parse(at(day, 15));
    s['settings'] = {'platformDeductionRates': {
      'Trendyol Go': 38.4, 'Yemeksepeti': 25,
    }};
    (s['orders'] as List<Json>).add(
      order(7, 'Masa', at('2026-11-13', 10), [('Synthetic', 330, 1)]));
    saveManualDailyPlatformSale(s, source: 'Yemeksepeti', day: day,
      grossCents: 20000, now: now);
    saveManualDailyPlatformSale(s, source: 'Yemeksepeti', day: '2026-11-19',
      grossCents: 10000, orderCount: 2, now: now);
    saveManualDailyPlatformSale(s, source: 'Yemeksepeti', day: '2026-11-13',
      grossCents: 40000, orderCount: 4, now: now);

    Future<void> showOverview() => tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: OverviewPanel(
        state: s, businessDay: day, onNavigate: (_) {}, now: now,
      ))),
    ));
    Finder delta(String key, String value) => find.descendant(
      of: find.byKey(ValueKey(key)), matching: find.text(value));
    String label(String key) =>
      tester.widget<Text>(find.byKey(ValueKey(key))).data!;

    await showOverview();
    const net = 'Bugünkü Net Ciro · Tahmini';
    expect(label('overview-kpi-$net'), formatTry(111800));
    // Local yesterday excludes the 18:00 order; daily yesterday includes it.
    expect(delta('overview-local-$net-yesterday', '%175'), findsOneWidget);
    expect(delta('overview-local-$net-week', '%100'), findsOneWidget);
    expect(delta('overview-daily-$net-yesterday', '%48'), findsOneWidget);
    expect(delta('overview-daily-$net-week', '%77'), findsOneWidget);
    expect(delta('overview-local-Sipariş-yesterday', '%200'), findsOneWidget);
    expect(delta('overview-daily-Sipariş-yesterday', 'Dün —'), findsOneWidget);
    expect(label('overview-kpi-Net Ortalama Sepet · Tahmini'), '—');
    expect(label('overview-platform-Yemeksepeti-gross'), formatTry(20000));
    expect(label('overview-platform-Yemeksepeti-net'), 'Tahmini Net: ${formatTry(15000)}');
    expect(delta('overview-platform-Yemeksepeti-yesterday', '%100'), findsOneWidget);
    expect(delta('overview-platform-Yemeksepeti-week', '%50'), findsOneWidget);
    expect(label('overview-platform-Trendyol Go-gross'), formatTry(50000));
    expect(label('overview-platform-Migros Yemek-gross'), '—');
    expect(delta('overview-platform-Migros Yemek-yesterday', 'Dün —'), findsOneWidget);

    // Missing commission only makes estimated net unknown. Gross and local
    // changes still work and no missing count is silently treated as zero.
    s['settings'] = {'platformDeductionRates': {'Trendyol Go': 38.4}};
    await showOverview();
    expect(label('overview-kpi-$net'), '—');
    expect(delta('overview-daily-$net-yesterday', 'Dün —'), findsOneWidget);
    expect(delta('overview-local-$net-yesterday', '%175'), findsOneWidget);
    expect(label('overview-platform-Yemeksepeti-net'), 'Tahmini Net: —');
    expect(delta('overview-platform-Yemeksepeti-yesterday', '%100'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('daily declaration replaces API amount and preserves edit history', () {
    final s = state();
    s['settings'] = {'platformDeductionRates': {'Trendyol Go': 38.4, 'Migros Yemek': 25}};
    final now = DateTime.parse(at(day, 15));
    saveManualDailyPlatformSale(s, source: 'Trendyol Go', day: day,
      grossCents: 100000, now: now);
    var sales = daySales(s, day);
    expect(sales.onlineGrossCents, 100000);
    expect(sales.estimatedNetRevenueCents, 127600);
    expect(sales.orderCountComplete, isFalse);
    expect(sales.estimatedNetAverageCents, isNull);
    expect(daySales(s, day, untilMinute: 15 * 60).onlineGrossCents, 50000);
    final stamp = manualDailyPlatformSale(s, 'Trendyol Go', day)!['updatedAt'] as String;
    expect(() => saveManualDailyPlatformSale(s, source: 'Trendyol Go', day: day,
      grossCents: 200000, now: now), throwsFormatException);
    saveManualDailyPlatformSale(s, source: 'Trendyol Go', day: day,
      grossCents: 100000, orderCount: 5, expectedUpdatedAt: stamp,
      now: now.add(const Duration(minutes: 1)));
    saveManualDailyPlatformSale(s, source: 'Migros Yemek', day: '2026-11-19',
      grossCents: 40000, orderCount: 2, now: now);
    sales = daySales(s, day);
    expect(sales.orders, 8);
    expect(sales.orderCountComplete, isTrue);
    expect(daySales(s, '2026-11-19').onlineGrossCents, 40000);
    final record = manualDailyPlatformSale(s, 'Trendyol Go', day)!;
    expect((record['history'] as List).length, 1);
    saveManualDailyPlatformSale(s, source: 'Trendyol Go', day: day,
      grossCents: 100000, orderCount: 5, withdraw: true,
      expectedUpdatedAt: record['updatedAt'] as String,
      now: now.add(const Duration(minutes: 2)));
    expect(daySales(s, day).onlineGrossCents, 50000);
    expect(hasManualDailySales(s, day), isFalse);
  });

  test('unknown deduction stays unknown, verified zero is valid', () {
    final s=state();
    s['settings']={'platformDeductionRates':{}};
    var sales=daySales(s,day);
    expect(sales.unknownDeductionSources,['Trendyol Go']);
    expect(sales.estimatedNetRevenueCents,isNull);
    expect(sales.estimatedNetAverageCents,isNull);
    expect(sales.localAverageCents,22000);
    s['settings']={'platformDeductionRates':{'Trendyol Go':0}};
    sales=daySales(s,day);
    expect(sales.estimatedNetRevenueCents,116000);
    expect(sales.estimatedNetAverageCents,29000);
    expect(daySales(emptyPosState(),day).estimatedNetRevenueCents,0);
  });

  test('platform snapshots, delivered status and Trendyol mirror match Finans', () {
    final s=state();
    s['settings']={'platformDeductionRates':{'Trendyol Go':38.4,'Migros Yemek':25}};
    (s['orders'] as List<Json>).addAll(<Json>[
      {...order(10,'Migros Yemek',at(day,11),[('Synthetic',100,1)]),
        'status':'Delivered','platformSnapshot':{'orderTotal':250}},
      {...order(11,'Yemeksepeti',at(day,12),[('Synthetic',200,1)]),'status':'New'},
      {...order(12,'Trendyol Go',at(day,12),[('Synthetic',500,1)]),'status':'Delivered'},
      {...order(13,'Migros Yemek',at(day,12),[('Synthetic',999,1)]),
        'status':'Delivered','testPackage':true},
    ]);
    final sales=daySales(s,day);
    expect(sales.channelCents['Migros Yemek'],25000);
    expect(sales.onlineGrossCents,75000);
    expect(sales.onlineDeductionCents,25450);
    expect(sales.estimatedNetRevenueCents,115550);
    expect(sales.orders,5);
    expect(sales.estimatedNetAverageCents,23110);
  });

  test('comparison can stop at the same time of day', () {
    final yesterday = daySales(state(), '2026-11-19', untilMinute: 13 * 60);
    expect(yesterday.orders, 1);
    expect(yesterday.revenueCents, 24000);
    expect(percentChange(36000, 24000), closeTo(50, 0.001));
    expect(percentChange(100, 0), isNull);
    expect(shiftDay('2026-03-01', -1), '2026-02-28');
    expect(turkishLongDate('2026-11-26'), '26 Kasım 2026, Perşembe');
  });

  test('collections split cash and card for local orders', () {
    final c = dayCollections(state(), day);
    expect(c.cashCents, 32000);
    expect(c.cardCents, 18000);
    expect(c.refundCents, 0);
  });

  test('top products rank by quantity across local orders', () {
    final top = topProducts(state(), day);
    expect(top.first.name, 'Falafel Dürüm');
    expect(top.first.quantity, 3);
    expect(top.first.cents, 48000);
    expect(top.map((p) => p.name), isNot(contains('Çay')));
  });

  test('live operations show open tables and unpaid amounts', () {
    final live = liveOperations(state(), day);
    expect(live.openTables, 1);
    expect(live.openTableCents, 16000);
    expect(live.unpaidCents, 16000);
    expect(live.openPickups, 0);
    expect(live.onlineNew, 1);
    expect(live.cancelledToday, 1);
  });

  test('peak hour uses arriving orders', () {
    final peak = peakHour(state(), day);
    expect(peak?.hour, 13);
    expect(peak?.orders, 2);
    expect(peakHour(emptyPosState(), day), isNull);
  });

  test('statement import preserves exact net, cancellations and repeat safety', () {
    final s = emptyPosState();
    final now = DateTime.utc(2026, 11, 30, 20);
    final statement = YemeksepetiStatement.parse(
      'date,time,id,gross_cents,net_cents,status,note\n'
      '2026-11-20,12:30,test-1,20000,11731,delivered,waiting_fee\n'
      '2026-11-20,13:30,test-2,7000,,cancelled,preventable_cancel\n'
      '2026-11-21,14:30,test-3,13000,8023,delivered,', now: now);
    expect(statement.rows.length, 3);
    expect(statement.delivered.length, 2);
    expect(statement.grossCents, 33000);
    expect(statement.netCents, 19754);
    statement.apply(s, expectedSnapshot: statement.snapshot(s), now: now);
    final sale = daySales(s, '2026-11-20');
    expect(sale.onlineGrossCents, 20000);
    expect(sale.estimatedOnlineNetCents, 11731);
    expect(sale.orders, 1);
    expect(asMaps(manualDailyPlatformSale(s, 'Yemeksepeti', '2026-11-20')!['importedOrders']).length, 2);
    final before = statement.snapshot(s);
    statement.apply(s, expectedSnapshot: before, now: now.add(const Duration(minutes: 1)));
    expect(statement.snapshot(s), before);
    expect(asMaps(s['orders']), isEmpty);
  });

  test('statement replacement is explicit and stale previews fail', () {
    final s = emptyPosState();
    final now = DateTime.utc(2026, 11, 30, 20);
    final p = YemeksepetiStatement.parse(
      'date,time,id,gross_cents,net_cents,status,note\n'
      '2026-11-20,12:30,test-1,20000,12000,delivered,', now: now);
    final old = p.snapshot(s);
    saveManualDailyPlatformSale(s, source: 'Yemeksepeti', day: '2026-11-20',
      grossCents: 5000, now: now);
    expect(() => p.apply(s, expectedSnapshot: old, replaceExisting: true, now: now), throwsFormatException);
    expect(p.existingDays(s), 1);
    final fresh = p.snapshot(s);
    expect(() => p.apply(s, expectedSnapshot: fresh, now: now), throwsFormatException);
    expect(p.snapshot(s), fresh);
    p.apply(s, expectedSnapshot: fresh, replaceExisting: true, now: now.add(const Duration(minutes: 1)));
    expect(daySales(s, '2026-11-20').estimatedOnlineNetCents, 12000);
    expect(asMaps(manualDailyPlatformSale(s, 'Yemeksepeti', '2026-11-20')!['history']).single['grossCents'], 5000);
  });

  test('statement rejects invalid cents, time, future dates and duplicate IDs', () {
    const header = 'date,time,id,gross_cents,net_cents,status,note\n';
    const valid = '2026-11-20,12:30,test-1,20000,12000,delivered,';
    final now = DateTime.utc(2026, 11, 30);
    for (final bad in [
      '2026-11-20,25:30,test-1,20000,12000,delivered,',
      '2026-11-20,12:30,test-1,20000,21000,delivered,',
      '2027-11-20,12:30,test-1,20000,12000,delivered,',
      '$valid\n$valid',
    ]) {
      expect(() => YemeksepetiStatement.parse(header + bad, now: now), throwsFormatException);
    }
  });

  testWidgets('imported day shows reported net and read-only order detail', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = emptyPosState();
    final now = DateTime.utc(2026, 11, 30, 20);
    final p = YemeksepetiStatement.parse(
      'date,time,id,gross_cents,net_cents,status,note\n'
      '2026-11-20,12:30,synthetic-a,20000,11731,delivered,\n'
      '2026-11-20,13:30,synthetic-b,7000,,cancelled,', now: now);
    p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: OverviewPanel(state: s, businessDay: '2026-11-20',
        now: now, onNavigate: (_) {}, onEdit: (_) => false),
    ))));
    expect(tester.widget<Text>(find.byKey(const ValueKey('overview-platform-Yemeksepeti-net'))).data,
      'Bildirilen Net: ${formatTry(11731)}');
    expect(find.byKey(const ValueKey('import-yemeksepeti')), findsOneWidget);
    final detail = find.byKey(const ValueKey('imported-yemeksepeti-orders'));
    await tester.ensureVisible(detail);
    await tester.tap(detail);
    await tester.pumpAndSettle();
    expect(find.text('12:30  ·  synthetic-a'), findsOneWidget);
    expect(find.text('13:30  ·  synthetic-b'), findsOneWidget);
    final remove = find.byKey(const ValueKey('exclude-yemeksepeti-synthetic-a'));
    expect(remove, findsOneWidget);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('İçe Aktarılan Siparişi Sil'), findsOneWidget);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(find.text('12:30  ·  synthetic-a'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('native orderDetails Turkish CSV handles BOM, quoting, decimals and cancellations', () {
    const csv = '\uFEFFRestoran Adı,Sipariş No,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç,Ödeme tutarı,Önlenebilir iptal ücreti,Sipariş ürünleri\r\n'
      'Demo,test-a,Teslim Edildi,2026-12-01 12:35,"1.580,00","957,66","900,00","0,00","Demo, ""extra"""\r\n'
      'Demo,test-b,İptal Edildi,2026-12-01 13:15,"420,00",,,"10,00",Demo\r\n';
    final now = DateTime.utc(2026, 12, 7, 12);
    final p = YemeksepetiStatement.parse(csv, now: now);
    expect(p.rows.length, 2);
    expect(p.delivered.length, 1);
    expect(p.grossCents, 158000);
    expect(p.netCents, 95766);
    expect(p.rows.last['note'], 'preventable_cancel');
    expect(p.rows.first['reportDetails']['products'], 'Demo, "extra"');
    expect(p.rows.last['reportDetails']['cancellationFeeCents'], 1000);
    final s = emptyPosState();
    p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
    expect(daySales(s, '2026-12-01').estimatedOnlineNetCents, 95766);
    expect(asMaps(s['orders']), isEmpty);
    expect(() => YemeksepetiStatement.parse(csv.replaceFirst('Teslim Edildi', 'Hazırlanıyor'), now: now), throwsFormatException);
    expect(() => YemeksepetiStatement.parse(csv.replaceFirst('"957,66"', '"oops"'), now: now), throwsFormatException);
  });

  test('native CSV atomically replaces seven old manual days and retains history', () {
    final s = emptyPosState();
    final now = DateTime.utc(2026, 12, 7, 12);
    final lines = <String>['Sipariş No,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç'];
    for (var i = 1; i <= 7; i++) {
      final day = '2026-12-0$i';
      saveManualDailyPlatformSale(s, source: 'Yemeksepeti', day: day,
        grossCents: 9000, now: now);
      lines.add('test-$i,Teslim Edildi,$day 11:00,"100,00","60,00"');
    }
    final p = YemeksepetiStatement.parse(lines.join('\n'), now: now);
    final before = p.snapshot(s);
    expect(p.existingDays(s), 7);
    expect(() => p.apply(s, expectedSnapshot: before, now: now), throwsFormatException);
    expect(p.snapshot(s), before);
    p.apply(s, expectedSnapshot: before, replaceExisting: true, now: now.add(const Duration(minutes: 1)));
    expect(p.existingDays(s), 0);
    for (var i = 1; i <= 7; i++) {
      final day = '2026-12-0$i';
      expect(daySales(s, day).onlineGrossCents, 10000);
      expect(daySales(s, day).estimatedOnlineNetCents, 6000);
      expect(asMaps(manualDailyPlatformSale(s, 'Yemeksepeti', day)!['history']).single['grossCents'], 9000);
    }
  });

  test('single imported order exclusion recomputes totals, preserves audit, guards stale edit', () {
    final s = emptyPosState();
    final now = DateTime.utc(2026, 12, 7);
    final p = YemeksepetiStatement.parse(
      'date,time,id,gross_cents,net_cents,status,note\n'
      '2026-12-01,12:00,test-a,10000,6000,delivered,\n'
      '2026-12-01,13:00,test-b,12000,7000,delivered,', now: now);
    p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
    final before = manualDailyPlatformSale(s, 'Yemeksepeti', '2026-12-01')!;
    final stamp = before['updatedAt'] as String;
    excludeImportedYemeksepetiOrder(s, day: '2026-12-01', id: 'test-a',
      expectedUpdatedAt: stamp, now: now.add(const Duration(minutes: 1)));
    expect(daySales(s, '2026-12-01').onlineGrossCents, 12000);
    expect(daySales(s, '2026-12-01').estimatedOnlineNetCents, 7000);
    expect(daySales(s, '2026-12-01').orders, 1);
    final after = manualDailyPlatformSale(s, 'Yemeksepeti', '2026-12-01')!;
    expect(asMaps(asMaps(after['history']).single['importedOrders']).length, 2);
    expect(() => excludeImportedYemeksepetiOrder(s, day: '2026-12-01', id: 'test-b',
      expectedUpdatedAt: stamp, now: now), throwsFormatException);
    expect(p.existingDays(s), 1);
    excludeImportedYemeksepetiOrder(s, day: '2026-12-01', id: 'test-b',
      expectedUpdatedAt: after['updatedAt'] as String, now: now.add(const Duration(minutes: 2)));
    expect(daySales(s, '2026-12-01').onlineGrossCents, 0);
    expect(daySales(s, '2026-12-01').estimatedOnlineNetCents, 0);
    expect(asMaps(s['orders']), isEmpty);
  });

  testWidgets('online Yemeksepeti archive filters date and status without operational actions', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = emptyPosState();
    final now = DateTime.utc(2026, 12, 7);
    final p = YemeksepetiStatement.parse(
      'date,time,id,gross_cents,net_cents,status,note\n'
      '2026-12-06,12:00,test-past,10000,6000,delivered,\n'
      '2026-12-06,13:00,test-cancel,12000,,cancelled,\n'
      '2026-12-07,13:00,test-today,12000,7000,delivered,', now: now);
    p.apply(s, expectedSnapshot: p.snapshot(s), now: now);
    Future<void> show(bool history, {String status = '', String query = '', String? selectedDay}) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: ImportedYemeksepetiArchive(
        state: s, businessDay: '2026-12-07', history: history,
        status: status, query: query, selectedDay: selectedDay))));
    await show(false);
    expect(find.text('test-today'), findsOneWidget);
    expect(find.text('test-past'), findsNothing);
    expect(find.text('Kabul Et'), findsNothing);
    expect(find.byKey(const ValueKey('archive-exclude-test-today')), findsNothing);
    await show(true);
    expect(find.text('test-past'), findsOneWidget);
    expect(find.text('test-cancel'), findsOneWidget);
    expect(find.text('test-today'), findsNothing);
    await show(true, status: 'Cancelled');
    expect(find.text('test-cancel'), findsOneWidget);
    expect(find.text('test-past'), findsNothing);
    await show(true, query: 'past', selectedDay: '2026-12-06');
    expect(find.text('test-past'), findsOneWidget);
    expect(find.text('test-cancel'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native product details are searchable, shown on tap and kept local', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final s = emptyPosState();
    final now = DateTime.utc(2026, 12, 7);
    final old = YemeksepetiStatement.parse(
      'date,time,id,gross_cents,net_cents,status,note\n'
      '2026-12-06,12:00,test-item,10000,6000,delivered,', now: now);
    old.apply(s, expectedSnapshot: old.snapshot(s), now: now);
    final p = YemeksepetiStatement.parse(
      'Sipariş No,Sipariş Durumu,Siparişin Alındığı Zaman,Ara Toplam,Tahmini Kazanç,Sipariş ürünleri,Ödeme Türü,Teslimat türü,Hazır Olma Zamanı,Komisyon\n'
      'test-item,Teslim Edildi,2026-12-06 12:00,"100,00","60,00","2 Synthetic Wrap, 1 Synthetic Drink",Online,Platform,2026-12-06 12:10,"20,00"', now: now);
    expect(p.existingDays(s), 1);
    p.apply(s, expectedSnapshot: p.snapshot(s), replaceExisting: true,
      now: now.add(const Duration(minutes: 1)));
    expect(daySales(s, '2026-12-06').onlineGrossCents, 10000);
    final r = asMaps(manualDailyPlatformSale(s, 'Yemeksepeti', '2026-12-06')!['importedOrders']).single;
    expect(r['reportDetails']['products'], '2 Synthetic Wrap, 1 Synthetic Drink');
    expect(r['reportDetails']['commissionCents'], 2000);
    expect(unregisteredFieldPaths(s), isEmpty);
    expect(projectForCloud(s).containsKey('manualDailyPlatformSales'), isFalse);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ImportedYemeksepetiArchive(
      state: s, businessDay: '2026-12-07', history: true, query: 'wrap'))));
    final row = find.byKey(const ValueKey('archive-detail-test-item'));
    expect(row, findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Yemeksepeti · Sipariş Detayı'), findsOneWidget);
    final product = tester.widget<SelectableText>(find.byKey(const ValueKey('imported-yemeksepeti-products')));
    expect(product.data, '2 Synthetic Wrap, 1 Synthetic Drink');
    expect(find.text('Online'), findsOneWidget);
    expect(find.text('2026-12-06 12:10'), findsOneWidget);
    expect(find.text('Komisyon'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
