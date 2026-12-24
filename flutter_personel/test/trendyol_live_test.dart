// Trendyol GO straight from the server's read, over the POS copy. Synthetic.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_core/rating_trend.dart' show starText;
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/trendyol_live.dart' hide Json;

Json live(String id, String status, int cents, String at) => {'source': 'Trendyol Go', 'packageId': id,
  'orderNumber': '9$id', 'status': status, 'totalCents': cents, 'createdAt': at, 'lines': [{'name': 'Falafel', 'qty': 2}]};

class _Mem implements SessionStore {
  final m = <String, String?>{};
  @override Future<String?> read(String key) async => m[key];
  @override Future<void> write(String key, String? value) async => m[key] = value;
}

void main() {
  const day = '2026-12-21';
  final mirror = [
    {'source': 'Trendyol Go', 'dailyNumber': 7, 'status': 'Created', 'totalCents': 24500, 'createdAt': '2026-12-21T10:00:00+00:00', 'closed': false},
    {'source': 'Yemeksepeti', 'dailyNumber': 8, 'status': 'Delivered', 'totalCents': 24500, 'createdAt': '2026-12-21T10:00:00+00:00', 'closed': true},
  ];

  test('the same order is not doubled: POS number, live status and items', () {
    final out = mergeLiveOrders(mirror, [
      live('1', 'Delivered', 24500, '2026-12-21T10:00:00.000Z'),
      live('2', 'Created', 9900, '2026-12-21T11:00:00.000Z'),
      live('3', 'Picking', 9900, '2026-12-20T20:30:00.000Z'), // yesterday in Istanbul
      live('4', 'Cancelled', 5000, '2026-12-21T12:00:00.000Z'),
    ], day);
    expect(out.map((o) => o['orderNumber'] ?? 'ys'), containsAll(['91', 'ys', '92']));
    expect(out, hasLength(3));
    final first = out.firstWhere((o) => o['packageId'] == '1');
    expect([first['dailyNumber'], first['status'], first['closed']], [7, 'Delivered', true]);
    expect(out.firstWhere((o) => o['source'] == 'Yemeksepeti'), mirror[1]);
    expect(mergeLiveOrders(const [], [live('4', 'Cancelled', 5000, '2026-12-21T12:00:00.000Z')], day, keepCancelled: true)
        .single['cancelled'], true);
  });

  test('Yemeksepeti from the inbox: joined with the POS row of the same source only', () {
    Json ys(String id, String status, int cents, String at) => {...live(id, status, cents, at), 'source': 'Yemeksepeti'};
    final out = mergeLiveOrders(mirror, [ys('y1', 'Delivered', 24500, '2026-12-21T10:00:00.000Z'),
      ys('y2', 'Picking', 7000, '2026-12-21T11:00:00.000Z'), ys('y3', 'Cancelled', 7000, '2026-12-21T11:30:00.000Z')], day);
    expect(out, hasLength(3));
    expect(out.firstWhere((o) => o['packageId'] == 'y1')['dailyNumber'], 8);
    expect(out.firstWhere((o) => o['source'] == 'Trendyol Go'), mirror[0]);
  });

  test('reviews: a new one is counted, an answered one moves from waiting', () {
    final pos = {'total': 10, 'average10': 40, 'waiting': 3, 'answered': 7, 'unread': 1,
      'distribution': {'1': 0, '2': 0, '3': 0, '4': 10, '5': 0},
      'reviews': [{'reviewId': 'a', 'createdAt': '2026-12-20T10:00:00.000Z', 'average': 40, 'replyStatus': 'waiting'}]};
    final out = mergeLiveReviews(pos, [
      {'reviewId': 'a', 'createdAt': '2026-12-20T10:00:00.000Z', 'average': 40, 'replyStatus': 'answered', 'replyText': 'Teşekkürler'},
      {'reviewId': 'b', 'createdAt': '2026-12-21T10:00:00.000Z', 'average': 51 - 1, 'replyStatus': 'waiting'},
    ], '2026-12-21T20:00:00Z');
    expect([out['total'], out['waiting'], out['answered'], out['unread'], out['average10']], [11, 3, 8, 2, 41]);
    expect((out['reviews'] as List).map((r) => (r as Map)['reviewId']), ['b', 'a']);
    expect((out['distribution'] as Map)['5'], 1);
    final alone = mergeLiveReviews(null, [{'reviewId': 'b', 'createdAt': '2026-12-21T10:00:00.000Z', 'average': 45, 'replyStatus': 'waiting'}], null);
    expect([alone['total'], alone['average10']], [1, 45]);
    // Our stars: exact with the totals of the POS, close without them.
    final now = DateTime.utc(2026, 12, 21, 12);
    expect(starText(ratingTrendOf(out, now)!.now.stars), '4,09');
    final exact = mergeLiveReviews({...pos, 'sums': {'n': 10, 'overall': 1210, 'parts': 10, 'flavor': 400, 'service': 400, 'delivery': 410},
      'reviews': [{'reviewId': 'a', 'customerName': 'Ayşe W', 'createdAt': '2026-12-20T10:00:00.000Z', 'average': 40, 'replyStatus': 'waiting'}]},
      [{'reviewId': 'a', 'createdAt': '2026-12-20T10:00:00.000Z', 'average': 40, 'replyStatus': 'answered'},
       {'reviewId': 'b', 'createdAt': '2026-12-21T10:00:00.000Z', 'average': 47, 'flavor': 50, 'service': 50, 'delivery': 40, 'replyStatus': 'waiting'}], null);
    expect(starText(ratingTrendOf(exact, now)!.now.stars), '4,09');
    expect(starText(ratingTrendOf(exact, now)!.now.deliveryStars), '4,09');
    expect((exact['reviews'] as List).last, containsPair('customerName', 'Ayşe W'));
    expect(ratingTrendOf(null, now), isNull);
  });

  test('Personel state gets the live orders; without them the screen still loads', () async {
    Json Function() view = () => {'status': 'ok', 'fresh': true, 'rev': 4, 'orders': [live('1', 'Created', 100, '2026-12-21T10:00:00Z')]};
    Json? inbox;
    CloudLink link({int code = 200}) => CloudLink(
      config: CloudConfig(base: Uri.parse('https://nohut-personel.pages.dev'),
        supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
      client: 'personel', store: _Mem(),
      http: MockClient((r) async => switch (r.url.pathSegments.last) {
        'login' => http.Response(jsonEncode({'accessToken': 'jwt', 'session': {'status': 'ok', 'username': 'syn', 'role': 'Personel',
          'is_owner': false, 'has_pin': true, 'grants': [], 'permission_version': 1}}), 200),
        'nohut_staff_state' => http.Response(jsonEncode({'status': 'ok', 'state': {'orders': []}}), 200),
        'nohut_platform_inbox_view' => inbox == null ? http.Response('{}', 404) : http.Response(jsonEncode(inbox), 200),
        'nohut_trendyol_live_view' => http.Response(jsonEncode(view()), code),
        _ => http.Response('{}', 404),
      }));
    final a = link();
    await a.login('syn', '12345');
    expect(((await a.staffBootstrap())['state'] as Map)['trendyolGoOrders'], hasLength(1));
    final b = link(code: 404);
    await b.login('syn', '12345');
    expect(((await b.staffBootstrap())['state'] as Map)['trendyolGoOrders'], isEmpty);
    view = () => {'status': 'ok', 'fresh': false, 'rev': 4, 'orders': [live('1', 'Created', 100, '2026-12-21T10:00:00Z')]};
    final c = link();
    await c.login('syn', '12345');
    expect(((await c.staffBootstrap())['state'] as Map)['trendyolGoOrders'], isEmpty, reason: 'an old copy is not shown as live');
    inbox = {'status': 'ok', 'rev': '20261221:1', 'orders': [{...live('y1', 'Created', 100, '2026-12-21T10:00:00Z'), 'source': 'Yemeksepeti'}]};
    final d = link();
    await d.login('syn', '12345');
    expect((((await d.staffBootstrap())['state'] as Map)['trendyolGoOrders'] as List).single, containsPair('source', 'Yemeksepeti'));
    inbox = {'status': 'empty'};
    final e = link();
    await e.login('syn', '12345');
    expect(((await e.staffBootstrap())['state'] as Map)['trendyolGoOrders'], isEmpty);
  });
}
