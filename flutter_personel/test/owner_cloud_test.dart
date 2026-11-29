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
        return http.Response(jsonEncode({'status': 'accepted'}), 200);
      case 'nohut_platform_cards_view':
        return http.Response(jsonEncode({'cards': [{'platform': 'Trendyol Go'}]}), 200);
      case 'nohut_sales_analytics_view':
        return http.Response(jsonEncode({'status': 'ok', 'sales': null}), 200);
      case 'nohut_owner_overview':
        return http.Response(jsonEncode({'status': 'ok', 'overview': {'day': '2026-11-29', 'cashCents': 1000, 'cardCents': 2500, 'orderCount': 3}}), 200);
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
        .having((e) => e.message, 'message', contains('Wi-Fi'))));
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
    await expectLater(api.request({'operation': 'managerWrite', 'requestId': 'x', 'action': 'other_create', 'data': {}}),
        throwsA(isA<FormatException>()));
  });
}
