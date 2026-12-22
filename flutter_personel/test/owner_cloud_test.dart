// Yönetici from anywhere: username + PIN through the cloud, owner only,
// read-only summary; LAN-only operations refuse with a clear message.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/owner_api.dart';

class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

final enqueued = <Map<String, dynamic>>[];

CloudLink link(bool owner) => CloudLink(
  config: CloudConfig(base: Uri.parse('https://nohut-yonetici.pages.dev'),
      supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
  client: 'yonetici', store: _Mem(),
  http: MockClient((r) async {
    switch (r.url.pathSegments.last) {
      case 'login':
        return http.Response(jsonEncode({'accessToken': 'jwt', 'session': {
          'status': 'ok', 'username': 'omer', 'role': owner ? 'Yönetici' : 'Personel', 'is_owner': owner,
          'has_pin': true, 'grants': [], 'permission_version': 1}}), 200);
      case 'logout':
        return http.Response('{}', 200);
      case 'nohut_payroll_week':
        return http.Response(jsonEncode({'ok': true, 'weekStart': '2026-11-23', 'today': '2026-11-30', 'rows': [], 'payments': [],
            'echo': jsonDecode(r.body)}), 200);
      case 'nohut_enqueue_command':
        enqueued.add(Map<String, dynamic>.from(jsonDecode(r.body) as Map));
        return http.Response(jsonEncode({'status': 'accepted', 'request_id': (jsonDecode(r.body) as Map)['p_request_id']}), 200);
      case 'nohut_owner_projection_view':
        final kind = (jsonDecode(r.body) as Map)['p_kind'];
        if (kind == 'platform_reviews') {
          return http.Response(jsonEncode({'status': 'empty'}), 200);
        }
        return http.Response(jsonEncode(kind == 'market_prices'
            ? {'status': 'ok', 'updatedAt': '2026-12-21T19:00:00Z', 'payload': {'items': [
                {'key': 'nohut', 'title': 'Nohut 1 kg', 'market': 'Synthetic Market', 'priceCents': 8950, 'previousPriceCents': 7990}]}}
            : {'status': 'ok', 'canReply': true, 'payload': {'averageRating': 4.7, 'totalReviewCount': 12,
                'reviews': [{'reviewId': 'rev-1', 'starRating': 'FIVE', 'comment': 'Harika'}]}}), 200);
      case 'nohut_platform_cards_view':
        return http.Response(jsonEncode({'cards': [{'platform': 'Trendyol Go'}]}), 200);
      case 'nohut_sales_analytics_view':
        return http.Response(jsonEncode({'status': 'ok', 'sales': null}), 200);
      case 'nohut_finance_month_view':
        final month = (jsonDecode(r.body) as Map)['p_month'];
        return http.Response(jsonEncode(month == '2026-12'
            ? {'status': 'ok', 'view': {'month': '2026-12', 'summary': {'totalExpensesCents': 12345}},
               'syncMeta': {'updatedAt': '2026-12-05T10:00:00.000Z', 'sourceRevision': 10}}
            : {'status': 'ok', 'view': null}), 200);
      case 'nohut_owner_overview':
        return http.Response(jsonEncode({'status': 'ok', 'overview': {'day': '2026-11-29', 'cashCents': 1000, 'cardCents': 2500, 'orderCount': 3}}), 200);
      case 'nohut_owner_overview_totals':
        return http.Response(jsonEncode({'status': 'ok', 'totals': {'monthCents': 9000, 'openAccountCents': 700}}), 200);
    }
    return http.Response('{}', 404);
  }));

void main() {
  test('owner signs in from anywhere and sees the cloud summary; others are refused', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final staff = OwnerApi();
    await staff.enableCloud('yonetici', link: link(false));
    await expectLater(staff.login('omer', '47302'), throwsA(isA<FormatException>()));
    expect(staff.paired, false);

    final api = OwnerApi();
    await api.enableCloud('yonetici', link: link(true));
    await api.login('omer', '47302');
    expect(api.paired, true);
    expect(api.cloudMode, true);
    final v = await api.overview('2026-11-29');
    expect(v['cashCents'], 1000);
    expect((v['totals'] as Map)['monthCents'], 9000);
    final pay = await api.request({'operation': 'ownerPayroll', 'weekStart': '2026-11-23'});
    expect(pay['weekStart'], '2026-11-23');
    expect((pay['echo'] as Map)['p_week_start'], '2026-11-23');
    expect((pay['echo'] as Map)['p_permission_version'], 1);
    final sales = await api.request({'operation': 'ownerSales', 'range': 'week'});
    expect(sales['message'], contains('henüz veri yok'));
    final cards = await api.request({'operation': 'ownerPlatforms'});
    expect(cards['canToggle'], false, reason: 'live provider writes never go through the cloud read');
    expect((cards['cards'] as List), hasLength(1));
    await expectLater(api.request({'operation': 'ownerPlatform', 'data': {}}), throwsA(isA<FormatException>()));
    await expectLater(api.request({'operation': 'ownerDemand'}), throwsA(isA<FormatException>()
        .having((e) => e.message, 'message', contains('Bulut verisi'))));
    await expectLater(api.request({'operation': 'ownerMenuWrite', 'data': {}}), throwsA(isA<FormatException>()
        .having((e) => e.message, 'message', contains('Wi-Fi'))));
    enqueued.clear();
    await api.submitOrder({'requestId': '00000000-0000-4000-8000-000000000001', 'source': 'Gel-Al', 'lines': []});
    expect(enqueued.single['p_action'], 'create_order', reason: 'owner orders use the Windows-acknowledged cloud command');
  });

  test('an authenticated owner uses cloud even with a remembered LAN pairing', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = OwnerApi();
    api.host = 'http://192.168.1.10:8787';
    api.serverId = 'synthetic-lan';
    api.employeeId = '5';
    expect(api.ownerLanPaired, true);
    final lanStore = api.finance!;
    lanStore.host = api.host;
    await api.enableCloud('yonetici', link: link(true));
    await api.login('omer', '47302');
    expect(api.cloudMode, true);
    expect(api.finance, isNot(same(lanStore)));
    expect(api.finance!.host, isNull);
    expect((await api.overview('2026-11-29'))['cashCents'], 1000);
    expect(await api.discover(), false);
  });

  test('Finans month is read from the cloud projection; a missing month says so', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = OwnerApi();
    await api.enableCloud('yonetici', link: link(true));
    await api.login('omer', '47302');
    final store = api.finance!;
    expect(store.cloudMonth, isNotNull);
    final m = await store.fetchMonth('2026-12');
    expect((m['summary'] as Map)['totalExpensesCents'], 12345);
    expect(m['revision'], 10);
    expect(m['snapshotAt'], '2026-12-05T10:00:00.000Z');
    expect((await store.cachedMonth('2026-12'))!['revision'], 10, reason: 'cached for offline reading');
    await expectLater(store.fetchMonth('2026-11'), throwsA(isA<FormatException>()
        .having((e) => e.message, 'message', contains('henüz veri yok'))));
  });

  test('payroll payment is queued for Windows with a stable cloud id; other writes refuse', () async {
    FlutterSecureStorage.setMockInitialValues({});
    enqueued.clear();
    final api = OwnerApi();
    await api.enableCloud('yonetici', link: link(true));
    await api.login('omer', '47302');
    Map<String, dynamic> req() => {'operation': 'managerWrite', 'requestId': 'apk0123456789abcdef01234567',
      'action': 'payroll_payment', 'data': {'employeeId': 3, 'weekStart': '2026-11-23', 'paidOn': '2026-11-30',
        'method': 'Nakit', 'kind': 'Ödeme', 'cashCents': 5000, 'bankCents': 0, 'expectedPaidCents': 0}};
    final r1 = await api.request(req());
    expect(r1['queued'], true);
    await api.request(req());
    expect(enqueued, hasLength(2));
    final a = enqueued[0], b = enqueued[1];
    expect(a['p_action'], 'payroll_payment');
    expect(a['p_request_id'], b['p_request_id'], reason: 'a retry is the same command');
    expect(a['p_request_id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect((a['p_payload'] as Map)['cashCents'], 5000);
    expect((a['p_payload'] as Map).containsKey('requestId'), false);
    // Every other Finans write goes through the generic cloud command.
    enqueued.clear();
    Map<String, dynamic> exp() => {'operation': 'managerWrite', 'requestId': 'apkexpense0123456789abcdef', 'action': 'other_create',
      'data': {'date': '2026-12-01', 'category': 'Diğer', 'name': 'Sentetik', 'amountCents': 1500, 'paymentMethod': 'Nakit'}};
    final e1 = await api.request(exp());
    await api.request(exp());
    expect(e1['queued'], true);
    expect(e1['pending'], true, reason: 'never shown as saved before Windows confirms');
    expect(enqueued.map((e) => e['p_action']).toSet(), {'finance_write'});
    expect(enqueued[0]['p_request_id'], enqueued[1]['p_request_id']);
    expect((enqueued[0]['p_payload'] as Map)['action'], 'other_create');
    expect(((enqueued[0]['p_payload'] as Map)['data'] as Map)['amountCents'], 1500);
    await expectLater(api.request({'operation': 'managerWrite', 'requestId': 'x', 'action': 'drop_all', 'data': {}}),
        throwsA(isA<FormatException>()));
  });

  test('Yönetici reads Market Fiyat and Google from the cloud and queues a review reply', () async {
    FlutterSecureStorage.setMockInitialValues({});
    enqueued.clear();
    final api = OwnerApi();
    await api.enableCloud('yonetici', link: link(true));
    await api.login('omer', '47302');
    final market = await api.request({'operation': 'ownerMarket'});
    expect(market['connected'], true);
    expect(((market['items'] as List).single as Map)['priceCents'], 8950);
    expect(market['updatedAt'], '2026-12-21T19:00:00Z');
    final google = await api.request({'operation': 'ownerGoogle'});
    expect(google['connected'], true);
    expect(google['canReply'], true);
    expect(((google['reviews'] as List).single as Map)['reviewId'], 'rev-1');
    final tgo = await api.request({'operation': 'ownerPlatformReviews'});
    expect(tgo['empty'], true);
    expect(tgo['reviews'], isEmpty);
    final r = await api.request({'operation': 'ownerGoogleReply', 'reviewId': 'rev-1', 'comment': '  Teşekkürler  ', 'confirmed': true});
    expect(r['queued'], true);
    final sent = enqueued.single;
    expect(sent['p_action'], 'google_review_reply');
    expect(sent['p_payload'], {'reviewId': 'rev-1', 'comment': 'Teşekkürler', 'confirmed': true});
    await expectLater(api.request({'operation': 'ownerGoogleReply', 'reviewId': 'rev-1', 'comment': ' '}),
        throwsA(isA<FormatException>()));
  });
}
