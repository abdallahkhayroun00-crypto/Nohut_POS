import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/remote_windows_auth.dart';
import 'package:nohut_falafel_desktop/remote_windows_supabase.dart';

const device = '11111111-1111-4111-8111-111111111111';
const factor = '22222222-2222-4222-8222-222222222222';
const challenge = '33333333-3333-4333-8333-333333333333';
const request = '44444444-4444-4444-8444-444444444444';
const publicKey = 'sb_publishable_synthetic_only';

class MemoryVault implements RemoteSessionVault {
  RemoteJson? data;
  @override
  Future<RemoteJson?> load() async => data;
  @override
  Future<void> save(RemoteJson value) async { data = {...value}; }
  @override
  Future<void> clear() async { data = null; }
}

class SyntheticServer {
  final calls = <String>[];
  bool owner = true, mfa = true, hasPin = false;
  String verdict = 'ok';
  bool rejectTotp = false;
  String expectedPin = '83924';
  Future<RemoteReply> send(Uri url, String method, Map<String, String> headers, Object? raw) async {
    final path = url.path;
    calls.add(path);
    expect(url.host, 'synthetic.supabase.co');
    expect(headers['apikey'], publicKey);
    final b = raw is Map ? raw : const {};
    if (path == '/auth/v1/token') {
      if (url.queryParameters['grant_type'] == 'password') {
        return (status: 200, data: {'access_token': 'synthetic-initial'});
      }
      return (status: 200, data: {'access_token': 'synthetic-refresh-access', 'refresh_token': 'rotated'});
    }
    if (path == '/auth/v1/user') return (status: 200, data: {
      'email': 'owner@example.invalid',
      'factors': [{'id': factor, 'factor_type': 'totp', 'status': 'verified'}],
    });
    if (path.endsWith('/challenge')) return (status: 200, data: {'id': challenge});
    if (path.endsWith('/verify') && rejectTotp) return (status: 403, data: null);
    if (path.endsWith('/verify')) return (status: 200, data: {
      'access_token': 'synthetic-mfa-access', 'refresh_token': 'synthetic-refresh',
    });
    if (path.endsWith('/nohut_register_device')) {
      expect(b['p_client'], 'yonetici');
      expect(b['p_device_id'], device);
      return (status: 204, data: null);
    }
    if (path.endsWith('/nohut_whoami')) {
      expect(b['p_client'], 'yonetici');
      return (status: 200, data: {'status': 'ok', 'username': 'owner',
        'is_owner': owner, 'mfa': mfa, 'permission_version': 7,
        'has_pin': hasPin, 'grants': ['dashboard.view']});
    }
    if (path.endsWith('/nohut_set_pin')) {
      hasPin = true;
      expect(b['p_pin'], expectedPin);
      return (status: 204, data: null);
    }
    if (path.endsWith('/nohut_verify_pin')) return (status: 200, data: verdict);
    if (path.endsWith('/nohut_owner_overview')) return (status: 200, data: {
      'status': 'ok', 'overview': {'orderCount': 3},
    });
    if (path.endsWith('/nohut_payroll_week')) {
      expect(b['p_client'], 'yonetici');
      expect(b['p_permission_version'], 7);
      return (status: 200, data: {'ok': verdict == 'ok',
        'weekStart': b['p_week_start'] ?? '2026-11-23', 'rows': []});
    }
    if (path.endsWith('/nohut_team_performance_view') ||
        path.endsWith('/nohut_sales_analytics_view')) {
      expect(b['p_client'], 'yonetici');
      expect(b['p_permission_version'], 7);
      return (status: 200, data: {'status': verdict,
        'syncMeta': {'range': b['p_range'], 'hasData': false}});
    }
    if (path.endsWith('/nohut_enqueue_command')) {
      expect(b['p_client'], 'yonetici');
      expect(b['p_permission_version'], 7);
      expect(b['p_request_id'], request);
      return (status: 200, data: {'status': 'accepted', 'request_id': request});
    }
    if (path.endsWith('/nohut_command_status')) return (status: 200, data: {
      'state': 'pending', 'request_id': request,
    });
    if (path.endsWith('/nohut_logout')) return (status: 204, data: null);
    if (path == '/auth/v1/logout') {
      expect(url.queryParameters['scope'], 'local');
      return (status: 204, data: null);
    }
    throw StateError('unexpected synthetic path');
  }
}

RemoteWindowsSupabase api(MemoryVault vault, SyntheticServer s, {bool allowCommands = false}) =>
  RemoteWindowsSupabase(base: Uri.parse('https://synthetic.supabase.co'),
    publicKey: publicKey, vault: vault, send: s.send, uuid: () => device,
    allowCommands: allowCommands);

Future<void> enroll(RemoteWindowsSupabase a) async {
  expect((await a.login('owner', '83924')).status, RemoteLoginStatus.verificationRequired);
  expect((await a.verifyOwner('synthetic-password', '123456', email: 'owner@example.invalid')).status,
    RemoteLoginStatus.authenticated);
}

void main() {
  test('new device needs provider password and TOTP before owner data', () async {
    final s = SyntheticServer(), v = MemoryVault();
    final a = api(v, s);
    await expectLater(a.overview(), throwsA(isA<RemoteRequestError>()));
    await enroll(a);
    expect(s.calls.indexOf('/auth/v1/factors/$factor/verify'),
      lessThan(s.calls.indexOf('/rest/v1/rpc/nohut_register_device')));
    expect(v.data!.keys.toSet(), {'device', 'refresh', 'username', 'email'});
    expect((await a.overview())['orderCount'], 3);
    await expectLater(a.enqueue(request, 'platform_action', {}), throwsFormatException);
    await a.cancel();
    expect(v.data, isNull);
    expect(s.calls, contains('/rest/v1/rpc/nohut_logout'));
    await expectLater(a.overview(), throwsA(isA<RemoteRequestError>()));
  });

  test('PIN recovery requires fresh MFA and preserves existing device identity', () async {
    final s = SyntheticServer(), v = MemoryVault();
    final a = api(v, s);
    await enroll(a);
    final before = s.calls.where((p) => p.endsWith('/nohut_set_pin')).length;
    final saved = {...v.data!};
    final recovery = RemoteWindowsSupabase(base: Uri.parse('https://synthetic.supabase.co'),
      publicKey: publicKey, vault: v, send: s.send,
      uuid: () => throw StateError('must reuse existing device'));
    s.rejectTotp = true;
    expect((await recovery.recoverPin('owner','58291','synthetic-password','123456',
      email:'owner@example.invalid')).status, RemoteLoginStatus.refused);
    expect(v.data, saved);
    expect(s.calls.where((p) => p.endsWith('/nohut_set_pin')).length, before);
    s.rejectTotp = false;
    s.expectedPin = '58291';
    expect((await recovery.recoverPin('owner','58291','synthetic-password','123456',
      email:'owner@example.invalid')).status, RemoteLoginStatus.authenticated);
    expect(v.data!['device'], device);
    expect(s.calls.where((p) => p.endsWith('/nohut_set_pin')).length, before + 1);
    expect((await recovery.overview())['orderCount'], 3);
  });

  test('trusted reopen verifies PIN and does not return data on wrong PIN', () async {
    final s = SyntheticServer(), v = MemoryVault();
    await enroll(api(v, s));
    final a = api(v, s);
    s.verdict = 'wrong';
    expect((await a.login('owner@example.invalid', '11111')).status, RemoteLoginStatus.refused);
    expect(v.data!['refresh'], 'rotated');
    await expectLater(a.overview(), throwsA(isA<RemoteRequestError>()));
    s.verdict = 'ok';
    expect((await a.login('owner', '83924')).status, RemoteLoginStatus.authenticated);
    expect((await a.overview())['orderCount'], 3);
  });

  test('PIN-only reopen requires an enrolled device and a valid server PIN', () async {
    final s = SyntheticServer(), v = MemoryVault();
    final fresh = api(v, s);
    expect((await fresh.resumeWithPin('83924')).status, RemoteLoginStatus.refused);
    expect(s.calls, isEmpty);
    await enroll(fresh);
    final reopened = api(v, s);
    s.verdict = 'wrong';
    expect((await reopened.resumeWithPin('11111')).status, RemoteLoginStatus.refused);
    await expectLater(reopened.overview(), throwsA(isA<RemoteRequestError>()));
    s.verdict = 'ok';
    expect((await reopened.resumeWithPin('83924')).status, RemoteLoginStatus.authenticated);
    expect((await reopened.overview())['orderCount'], 3);
    s.owner = false;
    expect((await reopened.resumeWithPin('83924')).status, RemoteLoginStatus.refused);
    expect(v.data, isNull);
    await expectLater(reopened.overview(), throwsA(isA<RemoteRequestError>()));
  });

  test('non-owner or missing MFA cannot obtain remote access or persist tokens', () async {
    for (final missingOwner in [true, false]) {
      final s = SyntheticServer()..owner = !missingOwner..mfa = missingOwner;
      final v = MemoryVault(), a = api(v, s);
      await a.login('owner', '83924');
      expect((await a.verifyOwner('synthetic-password', '123456', email: 'owner@example.invalid')).status,
        RemoteLoginStatus.refused);
      expect(v.data, isNull);
      expect(s.calls, isNot(contains('/rest/v1/rpc/nohut_set_pin')));
      await expectLater(a.overview(), throwsA(isA<RemoteRequestError>()));
    }
  });

  test('command adapter uses fixed remote role, stable request ID and pending status', () async {
    final s = SyntheticServer(), v = MemoryVault();
    final a = api(v, s, allowCommands: true);
    await enroll(a);
    await expectLater(a.enqueue(request, 'sync.full_resync', {}), throwsFormatException);
    expect((await a.enqueue(request, 'platform_action', {'action': 'accept', 'packageId': 'synthetic'}))['status'], 'accepted');
    expect((await a.commandStatus(request))['state'], 'pending');
    expect(s.calls.where((p) => p.endsWith('/nohut_enqueue_command')).length, 1);
  });

  test('report reads use current permission version and reject denied or invalid requests', () async {
    final s = SyntheticServer(), v = MemoryVault();
    final a = api(v, s);
    await expectLater(a.payrollWeek(null), throwsA(isA<RemoteRequestError>()));
    await enroll(a);
    expect((await a.payrollWeek('2026-11-23'))['weekStart'], '2026-11-23');
    expect((await a.teamPerformance('day'))['status'], 'ok');
    expect((await a.salesAnalytics('week'))['status'], 'ok');
    final before = s.calls.length;
    await expectLater(a.payrollWeek('2026-02-30'), throwsFormatException);
    await expectLater(a.salesAnalytics('invalid'), throwsFormatException);
    expect(s.calls.length, before);
    s.verdict = 'forbidden';
    await expectLater(a.payrollWeek(null), throwsA(isA<RemoteRequestError>()));
    await expectLater(a.teamPerformance('week'), throwsA(isA<RemoteRequestError>()));
  });
}
