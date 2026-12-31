import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/platform_status.dart';
import 'package:nohut_falafel_desktop/cloud_projection_reporter.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

void main() {
  final state = emptyPosState()
    ..['employees'] = [{'id': 5, 'name': 'Deniz', 'active': true, 'role': 'Personel'}];
  final now = DateTime.utc(2026, 12, 5, 12);

  test('sales payload matches the cloud contract (7x24 heatmap, platforms shape, revision)', () {
    final p = salesPayload(state, 'week', '2026-12-05', 12, now);
    final heat = p['heatmap'] as List;
    expect(heat.length, 7);
    expect(heat.every((r) => r is List && r.length == 24), isTrue);
    expect(p['platforms'], isA<List>());
    expect({'range', 'businessDay', 'from', 'to', 'calculatedAt', 'sourceRevision', 'daily', 'topProducts', 'heatmap', 'platforms', 'totals', 'note'},
        everyElement(isIn(p.keys.toSet())));
    expect(p['sourceRevision'], 12);
    expect(p.toString().toLowerCase(), isNot(contains('phone')));
  });

  test('performance payload matches the cloud contract', () {
    final p = performancePayload(state, 'week', '2026-12-05', 12, now);
    expect(p['people'], isA<List>());
    expect(p['unassigned'], isA<Map>());
    expect(p['totals'], isA<Map>());
    expect((p['note'] as String).length, lessThanOrEqualTo(400));
  });

  test('pushes every range once per revision/day, retries only failures', () async {
    final calls = <String>[];
    var revision = 7;
    var failNext = true;
    final r = CloudProjectionReporter(
      state: () => (data: state, revision: revision),
      clock: () => now,
      sink: (m, payload) async {
        calls.add('$m:${payload['range']}');
        if (failNext && m.endsWith('performance') && payload['range'] == 'day') { failNext = false; throw StateError('offline'); }
        return 'ok';
      },
    );
    var res = await r.push();
    expect((res.sent, res.failed, res.skipped), (7, 1, 0));
    res = await r.push();
    expect((res.sent, res.failed, res.skipped), (1, 0, 7), reason: 'only the failed one is retried');
    res = await r.push();
    expect((res.sent, res.skipped), (0, 8));
    revision = 8;
    res = await r.push();
    expect(res.sent, 8, reason: 'new source revision resends all');
  });

  test('finance months: current and previous Istanbul month, january wraps the year', () {
    expect(financeMonthsFor('2026-12-05'), ['2026-12', '2026-11']);
    expect(financeMonthsFor('2027-01-02'), ['2027-01', '2026-12']);
    final p = financeMonthPayload(state, '2026-12', 4, now);
    expect(p['month'], '2026-12');
    expect((p['view'] as Map)['month'], '2026-12');
    expect((p['view'] as Map).keys, containsAll(['summary', 'materials', 'weeklyPayroll', 'monthlyFixed', 'other']));
  });

  test('nothing is sent before the first committed revision', () async {
    final r = CloudProjectionReporter(state: () => (data: state, revision: 0), sink: (m, p) async => fail('no call'));
    final res = await r.push();
    expect((res.sent, res.failed, res.skipped), (0, 0, 0));
  });
  test('platform cards: read-only state only, deduped, never pending/audit', () async {
    final sent = <Map<String, Object?>>[];
    final card = PlatformCard(provider: 'trendyol_go', connection: PlatformConnection.connected,
      working: PlatformWorking.open, verifiedStoreId: 's1', verifiedStoreName: 'Nohut',
      lastVerifiedAt: DateTime.utc(2026, 12, 5, 11), scheduleState: 'within_hours', canToggleStore: true);
    final r = CloudProjectionReporter(
      state: () => (data: state, revision: 7), clock: () => now,
      sink: (m, p) async => 'ok',
      platformCards: () async => [card],
      platformSink: (a) async => sent.add(a),
    );
    await r.push();
    expect(sent.length, 3, reason: 'always the three providers');
    final t = sent.firstWhere((a) => a['p_provider'] == 'trendyol_go');
    expect(t['p_working_status'], 'OPEN');
    expect(t['p_can_toggle_store'], true);
    expect(t.keys.any((k) => k.contains('pending') || k.contains('audit')), isFalse);
    sent.clear();
    await r.push();
    expect(sent, isEmpty, reason: 'unchanged cards are not resent');
  });

  test('owner projections: market prices on change, Google at most every 10 minutes', () async {
    final sent = <String>[];
    var clock = now;
    var googleCalls = 0;
    final data = {...state, 'marketPrices': {'tracked': [
      {'key': 'nohut', 'title': 'Nohut 1 kg', 'market': 'Synthetic Market', 'priceCents': 8950, 'previousPriceCents': 7990},
    ]}, 'platformReviews': [
      {'platform': 'trendyol_go', 'reviewId': 't-1', 'createdAt': '2026-12-21T10:00:00.000Z',
        'rating': {'average': 45, 'flavor': 45}, 'comment': 'Lezzetli', 'products': ['Falafel Dürüm']},
    ]};
    final r = CloudProjectionReporter(
      state: () => (data: data, revision: 3), clock: () => clock,
      sink: (m, p) async => 'ok',
      ownerSink: (kind, payload) async => sent.add(kind),
      googleSnapshot: () async { googleCalls++; return {'averageRating': 4.7, 'reviews': [{'reviewId': 'r$googleCalls'}]}; },
    );
    await r.push();
    expect(sent, ['market_prices', 'platform_reviews', 'google_profile']);
    sent.clear();
    clock = now.add(const Duration(minutes: 2));
    await r.push();
    expect(sent, isEmpty, reason: 'market unchanged, Google not due');
    r.refreshGoogleSoon();
    await r.push();
    expect(sent, ['google_profile'], reason: 'a phone reply asks for a fresh Google state');
    expect(googleCalls, 2);
  });

  test('platform reviews payload: same rows as Geri Bildirimler, the name but no contact', () {
    final p = platformReviewsPayload({'platformReviews': [
      {'platform': 'trendyol_go', 'reviewId': 't-1', 'createdAt': '2026-12-21T10:00:00.000Z', 'orderNumber': '123',
        'rating': {'average': 45, 'flavor': 45}, 'comment': 'Lezzetli', 'products': ['Falafel'],
        'reply': {'text': 'Teşekkürler', 'status': 'APPROVED'}},
    ], 'trendyolGoOrders': [{'orderNumber': '123', 'customerName': 'Ayşe W', 'customerPhone': '000', 'deliveryAddress': 'Örnek Sokak'}]}, 4, now);
    final r = (p['reviews'] as List).single as Map;
    expect(p['total'], 1);
    expect(r['replyStatus'], 'answered');
    expect(r['replyText'], 'Teşekkürler');
    expect((r['orderNumber'], r['customerName']), ('123', 'Ayşe W'));
    expect('$p', isNot(anyOf(contains('customerPhone'), contains('Örnek Sokak'))));
    expect(p['sums'], containsPair('n', 1));
  });

  test('review duration uses only unique delivered matching order, clearly an estimate', () {
    final review = {'platform': 'trendyol_go', 'reviewId': 't-1', 'orderNumber': '123',
      'supplierId': 's', 'storeId': 'a', 'orderCreatedAt': '2026-12-21T09:00:00Z',
      'createdAt': '2026-12-21T10:00:00Z'};
    final order = {'orderId': '123', 'supplierId': 's', 'storeId': 'a',
      'createdAt': '2026-12-21T09:01:00Z', 'modifiedAt': '2026-12-21T09:35:00Z',
      'status': 'Delivered'};
    Object? duration(List<Map<String, Object?>> orders, {Map<String, Object?>? row}) {
      final p = platformReviewsPayload({'platformReviews': [row ?? review], 'trendyolGoOrders': orders}, 4, now);
      return ((p['reviews'] as List).single as Map)['deliveryMinutesEstimate'];
    }
    expect(duration([order]), 35);
    expect(duration([{...order, 'storeId': 'other'}]), isNull);
    expect(duration([{...order, 'status': 'Cancelled'}]), isNull);
    expect(duration([{...order, 'pickup': true}]), isNull);
    expect(duration([{...order, 'modifiedAt': '2026-12-21T11:00:00Z'}]), isNull);
    expect(duration([{...order}..remove('modifiedAt')]), isNull);
    expect(duration([order, {...order, 'packageId': 'different'}]), isNull);
    expect(duration([order], row: {...review, 'platform': 'migros_yemek'}), isNull);
  });
}
