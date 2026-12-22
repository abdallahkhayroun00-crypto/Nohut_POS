// Cloud mode: a phone away from the restaurant Wi-Fi signs in with username
// + PIN, reads the authorised state and queues commands for Windows.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_session.dart';
import 'package:nohut_personel/pos_api.dart';

class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

void main() {
  test('cloud sign-in, state read and queued order; nothing claims it is executed', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final seen = <http.Request>[];
    final mock = MockClient((r) async {
      seen.add(r);
      final name = r.url.pathSegments.last;
      switch (name) {
        case 'login':
          return http.Response(jsonEncode({'accessToken': 'jwt', 'session': {
            'status': 'ok', 'username': 'deniz', 'role': 'Personel', 'is_owner': false,
            'has_pin': true, 'grants': ['tables.view'], 'employee_id': 5, 'permission_version': 3}}), 200);
        case 'nohut_staff_state':
          return http.Response(jsonEncode({'status': 'ok', 'state': {'employees': [{'id': 5, 'name': 'Deniz', 'active': true}]}}), 200);
        case 'nohut_notifications_list':
          return http.Response.bytes(utf8.encode(jsonEncode({'items': [
            {'id': 'n1', 'category': 'payroll.due', 'title': 'Maaş günü', 'body': '3 kişi', 'createdAt': '2026-11-29T10:00:00Z', 'read': false},
            {'id': 'n2', 'category': 'report.daily', 'title': 'Gün sonu', 'read': true},
            {'category': 'x', 'title': 'no id'}]})), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        case 'nohut_command_status':
          return http.Response(jsonEncode({'request_id': (jsonDecode(r.body) as Map)['p_request_id'],
            'state': 'confirmed', 'result': {'orderNumber': '123', 'ok': true}}), 200);
        case 'nohut_enqueue_command':
          return http.Response(jsonEncode({'status': 'accepted', 'request_id': (jsonDecode(r.body) as Map)['p_request_id']}), 200);
      }
      return http.Response('{}', 404);
    });
    final link = CloudLink(
      config: CloudConfig(base: Uri.parse('https://nohut-personel.pages.dev'),
          supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
      client: 'personel', store: _Mem(), http: mock);
    final api = NohutApi(client: mock);
    await api.enableCloud('personel', link: link);
    expect(api.paired, false);
    await link.login('deniz', '47302');
    expect(api.cloudMode, true);
    expect(api.paired, true);
    expect(api.signedIn, true);
    expect(api.sessionEmployeeId, 5);
    final boot = await api.bootstrap();
    expect((boot['state'] as Map)['orders'], isEmpty);
    final feed = await api.notificationFeed();
    expect(feed.map((e) => e['id']), ['n1', 'n2'], reason: 'items without an id are dropped');
    expect(feed.first['title'], 'Maaş günü');
    expect(feed.last['read'], true);
    final request = requestId();
    final r = await api.submitOrder({'requestId': request, 'staffId': 5, 'lines': []});
    expect(r['pending'], true, reason: 'queued for Windows, not executed');
    final enq = seen.lastWhere((x) => x.url.pathSegments.last == 'nohut_enqueue_command');
    final body = jsonDecode(enq.body) as Map;
    expect(body['p_action'], 'create_order');
    expect((body['p_payload'] as Map).containsKey('staffId'), false, reason: 'identity comes from the session');
    expect(enq.headers['Authorization'], 'Bearer jwt');
    expect(body['p_request_id'], request);
    expect((await link.confirmOrder(request))['orderNumber'], '123');
    expect((jsonDecode(seen.last.body) as Map)['p_request_id'], request);
  });

  test('pending order keeps the same request id; retry is a duplicate, the phone number is never sent', () async {
    final states = ['pending', 'pending', 'confirmed'];
    final enqueued = <Map>[];
    final mock = MockClient((r) async {
      final name = r.url.pathSegments.last;
      final body = r.body.isEmpty ? {} : jsonDecode(r.body) as Map;
      switch (name) {
        case 'login':
          return http.Response(jsonEncode({'accessToken': 'jwt', 'session': {
            'status': 'ok', 'username': 'deniz', 'role': 'Personel', 'is_owner': false,
            'has_pin': true, 'grants': ['orders.create'], 'employee_id': 5, 'permission_version': 3}}), 200);
        case 'nohut_enqueue_command':
          enqueued.add(body);
          return http.Response(jsonEncode({'status': enqueued.length == 1 ? 'accepted' : 'duplicate', 'request_id': body['p_request_id']}), 200);
        case 'nohut_command_status':
          final s = states.isEmpty ? 'confirmed' : states.removeAt(0);
          return http.Response(jsonEncode({'request_id': body['p_request_id'], 'state': s,
            if (s == 'confirmed') 'result': {'orderNumber': '7'}}), 200);
      }
      return http.Response('{}', 404);
    });
    FlutterSecureStorage.setMockInitialValues({});
    final link = CloudLink(
      config: CloudConfig(base: Uri.parse('https://nohut-personel.pages.dev'),
          supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
      client: 'personel', store: _Mem(), http: mock)..pollEvery = Duration.zero;
    await link.login('deniz', '24680');
    final id = requestId();
    final order = {'requestId': id, 'staffId': 5, 'source': 'Gel-Al', 'serviceMode': 'Yerinde',
      'customer': {'name': 'Ayşe', 'phone': '555', 'time': '12:30'}, 'lines': [{'productId': 1, 'qty': 1}]};
    await link.enqueue('create_order', order);
    await link.enqueue('create_order', order); // user pressed again
    expect(enqueued.map((b) => b['p_request_id']).toSet(), {id}, reason: 'one command, never a second order');
    final payload = enqueued.first['p_payload'] as Map;
    // Owner 2026-12-22: the name goes to Açık Hesaplar; the number stays here.
    expect(payload['customer'], {'time': '12:30', 'name': 'Ayşe'});
    expect(payload['serviceMode'], 'Yerinde');
    expect((await link.confirmOrder(id))['orderNumber'], '7');
  });

  test('cloud payment carries the order as seen; a POS refusal is shown, not success', () async {
    final enqueued = <Map>[];
    var status = 'conflict';
    final mock = MockClient((r) async {
      final name = r.url.pathSegments.last;
      final body = r.body.isEmpty ? {} : jsonDecode(r.body) as Map;
      switch (name) {
        case 'login':
          return http.Response(jsonEncode({'accessToken': 'jwt', 'session': {
            'status': 'ok', 'username': 'deniz', 'role': 'Personel', 'is_owner': false,
            'has_pin': true, 'grants': ['tables.view', 'payments.take'], 'employee_id': 5, 'permission_version': 3}}), 200);
        case 'nohut_staff_state':
          return http.Response(jsonEncode({'status': 'ok', 'state': {
            'employees': [{'id': 5, 'name': 'Deniz', 'active': true}],
            'orders': [{'id': 41, 'source': 'Masa', 'table': 2, 'totalCents': 28000, 'paidCents': 0, 'dueCents': 28000}]}}), 200);
        case 'nohut_enqueue_command':
          enqueued.add(body);
          return http.Response(jsonEncode({'status': 'accepted', 'request_id': body['p_request_id']}), 200);
        case 'nohut_command_status':
          return http.Response.bytes(utf8.encode(jsonEncode({'request_id': body['p_request_id'], 'state': status,
            'result': status == 'confirmed' ? {'ok': true} : {'message': 'Veriler değişti; yenileyip tekrar deneyin'}})), 200,
            headers: {'content-type': 'application/json; charset=utf-8'});
      }
      return http.Response('{}', 404);
    });
    FlutterSecureStorage.setMockInitialValues({});
    final link = CloudLink(
      config: CloudConfig(base: Uri.parse('https://nohut-personel.pages.dev'),
          supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
      client: 'personel', store: _Mem(), http: mock)..pollEvery = Duration.zero;
    final api = NohutApi(client: mock);
    await api.enableCloud('personel', link: link);
    await link.login('deniz', '47302');
    final c = PersonelController(api, StaffNotifications());
    await c.refreshAfterWrite();
    final pay = {'requestId': requestId(), 'expectedRevision': 0, 'staffId': 5, 'action': 'pay', 'orderId': 41,
      'method': 'Kart', 'amountCents': 28000, 'confirmed': true, 'printReceipt': false};
    expect(await c.orderAction(pay), 'Veriler değişti; yenileyip tekrar deneyin');
    final sent = enqueued.single['p_payload'] as Map;
    expect(enqueued.single['p_action'], 'record_payment');
    expect(sent['expectedOrder'], {'totalCents': 28000, 'paidCents': 0, 'dueCents': 28000, 'table': 2});
    status = 'confirmed';
    expect(await c.orderAction({...pay, 'requestId': requestId()}), isNull);
    // Delete never carries a precondition (the POS never rebases it).
    await link.enqueue('delete_order', {'requestId': requestId(), 'expectedRevision': 0, 'action': 'delete',
      'orderId': 41, 'confirmed': true, 'reason': 'x'});
    expect((enqueued.last['p_payload'] as Map).containsKey('expectedOrder'), false);
  });

  test('Yönetici new device: POS approval, then the POS code finishes the sign-in', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final bodies = <Map>[];
    var approved = false;
    final mock = MockClient((r) async {
      final name = r.url.pathSegments.last;
      final body = jsonDecode(r.body) as Map;
      bodies.add({'action': name, ...body});
      switch (name) {
        case 'join':
          return http.Response(jsonEncode({'pending': true, 'device': true}), 202);
        case 'join-status':
          expect(body['device'], true, reason: 'device flow keeps no session; it polls with the PIN');
          if (!approved) return http.Response(jsonEncode({'pending': true, 'device': true}), 202);
          if (body['code'] == null) return http.Response(jsonEncode({'pending': true, 'device': true, 'codeRequired': true}), 202);
          if (body['code'] != '204913') return http.Response(jsonEncode({'error': 'wrong_code'}), 403);
          return http.Response(jsonEncode({'accessToken': 'jwt', 'session': {
            'status': 'ok', 'username': 'omer1', 'role': 'Yönetici', 'is_owner': true,
            'has_pin': true, 'grants': [], 'employee_id': 1, 'permission_version': 1}}), 200);
      }
      return http.Response('{}', 404);
    });
    final link = CloudLink(
      config: CloudConfig(base: Uri.parse('https://nohut-yonetici.pages.dev'),
          supabase: Uri.parse('https://abc.supabase.co'), publishableKey: 'sb_publishable_${'x' * 24}'),
      client: 'yonetici', store: _Mem(), http: mock);
    expect(await link.join('omer1', '48263'), false);
    expect(link.deviceApproval, true);
    expect(link.codeRequired, false);
    expect(await link.joinStatus('omer1', '48263'), false);
    approved = true;
    expect(await link.joinStatus('omer1', '48263'), false);
    expect(link.codeRequired, true);
    await expectLater(link.joinStatus('omer1', '48263', code: '111111'), throwsA(isA<FormatException>()));
    expect(await link.joinStatus('omer1', '48263', code: '204913'), true);
    expect(link.info?.isOwner, true);
    expect(bodies.where((b) => b['action'] == 'join-status').last['code'], '204913');
  });
}
