// Trendyol Go returns: reading, linking, totals, alerts and the two answers.
// Synthetic orders only; no request leaves the test.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/report_period.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/daily_report.dart';
import 'package:nohut_falafel_desktop/notification_events.dart';
import 'package:nohut_falafel_desktop/online_orders.dart';
import 'package:nohut_falafel_desktop/order_ledger.dart';
import 'package:nohut_falafel_desktop/overview_metrics.dart' show daySales;
import 'package:nohut_falafel_desktop/platform_net.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_notices.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/trendyol_admin.dart';
import 'package:nohut_falafel_desktop/trendyol_go_readonly.dart';
import 'package:nohut_falafel_desktop/trendyol_returns.dart';
import 'package:nohut_falafel_desktop/trendyol_returns_ui.dart';

final created = DateTime.utc(2026, 12, 23, 18, 3);

Json order({int total = 100000, String package = 'pk-1'}) => {
  'source': 'Trendyol Go', 'supplierId': '12345', 'storeId': '9', 'packageId': package, 'orderNumber': '900100',
  'status': 'Delivered', 'createdAt': '2026-12-23T17:10:00.000Z', 'totalCents': total, 'testPackage': false,
  'dailyNumber': 7, 'numberDay': '2026-12-23',
  'lines': [{'name': 'Örnek Meze', 'qty': 1, 'unitPriceCents': 20000}],
  'lineFacts': [
    {'name': 'Örnek Meze', 'itemIds': ['1001']}, {'name': 'Örnek Tatlı', 'itemIds': ['1002']},
  ],
};

Json claim({List<String> status = const ['WaitingInAction', 'WaitingInAction'], String package = 'pk-1',
    String refund = 'PAY_BACK', bool pays = true, String id = 'c-1'}) => {
  'id': id, 'orderNumber': '900100', 'orderId': 1, 'storeId': 9, 'packageId': package,
  'createdDate': created.millisecondsSinceEpoch, 'type': 'Standard', 'totalPrice': 500.0, 'sellerRefundType': refund,
  'claimItems': [
    for (final (i, price) in [200.0, 300.0].indexed) {
      'id': 'i-$i', 'lineItemId': 1001 + i, 'status': status[i], 'note': 'Yanlış geldi',
      'customerClaimItemReason': {'id': 4004, 'name': 'Yanlış ürün', 'code': 'OTHER'},
      'completionClaimItemReason': status[i] == 'Accepted' ? {'id': 1, 'reasonText': 'Kabul', 'isSellerPaid': pays} : null,
      'price': price, 'imageUrls': ['https://example.com/a.jpeg'],
    },
  ],
};

Json stateWith(Json raw, {Json? o}) {
  final s = <String, dynamic>{'trendyolGoOrders': [o ?? order()]};
  mergeTgoReturns(s, [normalizeTgoReturn(raw, '12345')!], created.add(const Duration(minutes: 1)));
  return s;
}

int back(Json s) => tgoReturnedCents(s).values.fold(0, (a, b) => a + b);

void main() {
  test('a request keeps products, reason, note and its order', () {
    final s = stateWith(claim()), r = tgoReturns(s).single;
    expect(tgoReturnState(r), 'waiting');
    expect(tgoReturnOrder(s, r)?['packageId'], 'pk-1');
    expect(tgoReturnLines(r, tgoReturnOrder(s, r)), ['1 × Örnek Meze · ${formatTry(20000)}', '1 × Örnek Tatlı · ${formatTry(30000)}']);
    expect(tgoReturnReason(r), 'Yanlış ürün');
    expect(tgoReturnDeadline(r), created.add(const Duration(hours: 24)));
    expect(tgoReturnTimeLeft(r, created.add(const Duration(minutes: 4))), '23 sa 56 dk kaldı');
    // Without a package id yet, the order number links it.
    final later = stateWith(claim(package: '0'));
    expect(tgoReturnOrder(later, tgoReturns(later).single)?['packageId'], 'pk-1');
  });

  test('only accepted money the restaurant pays lowers the sale', () {
    expect(back(stateWith(claim())), 0);
    expect(back(stateWith(claim(status: ['Unresolved', 'Unresolved']))), 0);
    expect(back(stateWith(claim(status: ['Rejected', 'Rejected']))), 0);
    expect(back(stateWith(claim(status: ['Accepted', 'Accepted']))), 50000);
    expect(back(stateWith(claim(status: ['Accepted', 'Rejected']))), 20000);
    expect(back(stateWith(claim(status: ['Accepted', 'Accepted'], pays: false))), 0);
    expect(back(stateWith(claim(status: ['Accepted', 'Accepted'], refund: 'PRODUCT_RESEND'))), 0);
    // Never more than the order itself.
    expect(back(stateWith(claim(status: ['Accepted', 'Accepted']), o: order(total: 30000))), 30000);
  });

  test('a total Trendyol lowered by itself is not taken off twice', () {
    final s = stateWith(claim(status: ['Accepted', 'Accepted']));
    s['trendyolGoOrders'] = [order(total: 50000)];
    expect(back(s), 0);
  });

  test('reports of the day follow, the order row does not change', () {
    final s = stateWith(claim(status: ['Accepted', 'Accepted']));
    expect(tgoOrders(s).single['totalCents'], 100000);
    final net = deliveryNetEstimates(s, (_) => true).firstWhere((e) => e.source == 'Trendyol Go');
    expect((net.orderCount, net.grossCents), (1, 50000));
    final day = buildDailyReport(s, '2026-12-23', now: DateTime.utc(2026, 12, 24, 9));
    expect((day['sales'] as Map)['onlineGrossCents'], 50000);
    expect((day['hourlyCents'] as List)[20], 50000);
    expect(daySales(s, '2026-12-23').channelCents['Trendyol Go'], 50000);
    final row = orderLedger(s, const ReportPeriod('2026-12-23', '2026-12-23')).single;
    expect((row.grossCents, row.note), (50000, '${formatTry(50000)} iade düşüldü'));
  });

  test('an unchanged answer writes nothing; first times are kept', () {
    final s = stateWith(claim());
    expect(mergeTgoReturns(s, [normalizeTgoReturn(claim(), '12345')!], created.add(const Duration(hours: 1))), isFalse);
    final seen = tgoReturns(s).single['waitingSeenAt'];
    expect(mergeTgoReturns(s, [normalizeTgoReturn(claim(status: ['Accepted', 'Accepted']), '12345')!],
      created.add(const Duration(hours: 2))), isTrue);
    expect(tgoReturns(s).single['waitingSeenAt'], seen);
    expect(tgoReturns(s).single['closedSeenAt'], isNotNull);
  });

  test('alerts: once when new, reminders while waiting, then the result', () {
    List<String> ids(Json s, int hours) => [for (final e in tgoReturnEvents(s, created.add(Duration(hours: hours)))) '${e['eventId']}'.split(':').last];
    final s = stateWith(claim());
    expect(ids(s, 0), ['new']);
    expect(ids(s, 4), ['new', '3h']);
    expect(ids(s, 22), ['new', '3h', '21h']);
    mergeTgoReturns(s, [normalizeTgoReturn(claim(status: ['Accepted', 'Accepted']), '12345')!], created.add(const Duration(hours: 5)));
    expect(ids(s, 22), ['new', 'closed']);
    // Finished before the POS ever saw it: history, no alert.
    expect(ids(stateWith(claim(status: ['Accepted', 'Accepted'])), 1), isEmpty);
    expect(hasOwnPopup({'category': 'order.platform', 'eventId': 'tgo:return:c-1:new'}), isTrue);
    expect(hasOwnPopup({'category': 'order.platform', 'eventId': 'tgo:return:c-1:3h'}), isFalse);
    expect(hasOwnPopup({'category': 'order.platform', 'eventId': 'tgo:pk-1:new'}), isTrue);
  });

  group('with a store', () {
    late Directory dir;
    late PosStore store;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('returns');
      store = PosStore(databaseFile: '${dir.path}/pos.sqlite');
      final snap = store.read(), next = copyJson(snap.data)..['trendyolGoOrders'] = [order()];
      expect(store.replace(next, snap.revision).ok, isTrue);
    });
    tearDown(() { store.dispose(); dir.deleteSync(recursive: true); });

    test('read, notify, accept: only the confirmed products are sent', () async {
      final calls = <(String, String, Json?)>[], fresh = <Json>[];
      var status = ['WaitingInAction', 'WaitingInAction'];
      final tgo = TrendyolGoReadonly(store, onNewReturns: fresh.addAll, claims: (c) => TgoMealAdmin(c, transport: (m, uri, body) async {
        calls.add((m, uri.path, body));
        if (m == 'PUT') { status = ['Accepted', 'WaitingInAction']; return const TgoResponse(200, {}); }
        return TgoResponse(200, {'totalPages': 1, 'content': [claim(status: status)]});
      }))..credentials = const TgoCredentials('12345', 'k', 's', 'a@b.com')..status = 'Bağlı · Salt okunur';
      addTearDown(tgo.dispose);
      await tgo.syncReturns();
      await tgo.syncReturns();
      expect(fresh.length, 1);
      expect(calls.map((c) => c.$1), everyElement('GET'));
      expect(recordOperationalNotifications(store), contains('tgo:return:c-1:new'));
      final row = tgoReturns(store.read().data).single;
      expect(await tgo.answerReturn(row, ['i-0']), isTrue);
      final put = calls.singleWhere((c) => c.$1 == 'PUT');
      expect(put.$2, '/integrator/claim/meal/suppliers/12345/claims/c-1/accept');
      expect(put.$3, {'claimItemIds': ['i-0']});
      expect(back(store.read().data), 20000);
      expect(asMaps(store.read().data['tgoOperationAudit']).last['action'], 'return_accept');
      // Already answered: nothing more is sent.
      await expectLater(tgo.answerReturn(row, ['i-0']), throwsFormatException);
      expect(calls.where((c) => c.$1 == 'PUT').length, 1);
    });

    test('contest sends reason and note; 404 points to the panel; a failed read keeps the rows', () async {
      var code = 200;
      Json? sent;
      final tgo = TrendyolGoReadonly(store, claims: (c) => TgoMealAdmin(c, transport: (m, uri, body) async {
        if (m == 'PUT') { sent = body; return TgoResponse(code, const {}); }
        return code == 500 ? const TgoResponse(500, {}) : TgoResponse(200, {'totalPages': 1, 'content': [claim()]});
      }))..credentials = const TgoCredentials('12345', 'k', 's', 'a@b.com')..status = 'Bağlı · Salt okunur';
      addTearDown(tgo.dispose);
      await tgo.syncReturns();
      final row = tgoReturns(store.read().data).single;
      expect(await tgo.answerReturn(row, ['i-1'], contestReason: 5000, note: 'Doğru ürün'), isFalse);
      expect(sent, {'claimItemIds': ['i-1'], 'reasonId': 5000, 'note': 'Doğru ürün'});
      code = 404;
      await expectLater(tgo.answerReturn(row, ['i-1'], contestReason: 5000, note: 'x'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('panelinden'))));
      code = 500;
      await tgo.syncReturns();
      expect(tgo.returnsError, isNotEmpty);
      expect(tgoReturns(store.read().data).length, 1);
    });
  });

  Future<void> shot(WidgetTester t, String name) async {
    final dir = Platform.environment['NOHUT_RENDER_DIR'];
    if (dir == null) return;
    await t.runAsync(() async {
      final image = await (t.binding.renderViews.first.debugLayer! as OffsetLayer).toImage(Offset.zero & t.view.physicalSize);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
  }
  Future<void> fonts(WidgetTester t) => t.runAsync(() async {
    if (Platform.environment['NOHUT_RENDER_DIR'] == null) return;
    Future<void> load(String family, List<String> files) =>
        (files.fold(FontLoader(family), (l, f) => l..addFont(rootBundle.load(f)))).load();
    await load(NohutBrand.bodyFont, ['assets/brand/fonts/Barlow-Regular.ttf', 'assets/brand/fonts/Barlow-Bold.ttf']);
    await load(NohutBrand.headingFont, ['assets/brand/fonts/BreeSerif-Regular.ttf']);
    await load('MaterialIcons', ['fonts/MaterialIcons-Regular.otf']);
  });

  for (final width in [760.0, 1360.0]) {
    testWidgets('the section and both answers at $width', (t) async {
      await fonts(t);
      t.view..physicalSize = Size(width, 900)..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('returns_ui'), store = PosStore(databaseFile: '${dir.path}/p.sqlite');
      final tgo = TrendyolGoReadonly(store);
      addTearDown(() { tgo.dispose(); store.dispose(); dir.deleteSync(recursive: true); });
      final s = stateWith(claim());
      mergeTgoReturns(s, [normalizeTgoReturn(claim(id: 'c-2', status: ['Accepted', 'Accepted']), '12345')!], created);
      final answers = <(List<String>, int?, String)>[];
      Widget app(Widget child) => MaterialApp(theme: NohutBrand.theme(), debugShowCheckedModeBanner: false,
        home: Scaffold(body: SingleChildScrollView(
          padding: const EdgeInsets.all(20), child: child)));
      await t.pumpWidget(app(OnlineOrders(integration: tgo, businessDay: '2026-12-23', orders: tgoOrders(s),
        onReprint: (_) {}, initialSource: 'Trendyol Go', statementState: s, onEditStatement: (_) => true)));
      expect(find.text('İadeler (1)'), findsOneWidget);
      await shot(t, 'returns_today_${width.toInt()}');
      await t.tap(find.byKey(const ValueKey('return-alert-open')));
      await t.pumpAndSettle();
      expect(find.byType(TgoReturnCard), findsNWidgets(2));
      expect(t.takeException(), isNull);
      await shot(t, 'returns_list_${width.toInt()}');
      final row = tgoReturns(s).first;
      await t.pumpWidget(app(TgoReturnCard(row: row, order: order(), now: created, canWrite: true,
        onAnswer: (ids, reason, note) async { answers.add((ids, reason, note)); return true; })));
      await t.tap(find.byKey(const ValueKey('return-accept-c-1')));
      await t.pumpAndSettle();
      await shot(t, 'returns_accept_${width.toInt()}');
      expect(answers, isEmpty);
      await t.tap(find.byKey(const ValueKey('return-item-i-1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('return-send')));
      await t.pumpAndSettle();
      expect(answers.single.$1, ['i-0']);
      expect(answers.single.$2, isNull);
      await t.pump(const Duration(seconds: 10));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('return-contest-c-1')));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(find.byKey(const ValueKey('return-send'))).onPressed, isNull);
      await t.tap(find.byKey(const ValueKey('return-reason')));
      await t.pumpAndSettle();
      await t.tap(find.text(tgoContestReasons[5003]!).last);
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('return-note')), 'Eksik yok');
      await t.pumpAndSettle();
      await shot(t, 'returns_contest_${width.toInt()}');
      await t.tap(find.byKey(const ValueKey('return-send')));
      await t.pumpAndSettle();
      expect(answers.last.$1, ['i-0', 'i-1']);
      expect((answers.last.$2, answers.last.$3), (5003, 'Eksik yok'));
      await t.pump(const Duration(seconds: 10));
    });
  }
}
