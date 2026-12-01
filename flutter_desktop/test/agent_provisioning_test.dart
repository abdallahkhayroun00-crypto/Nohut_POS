// One-time Windows agent provisioning against a faithful fake Supabase
// (GoTrue password + TOTP, bootstrap ticket, owner session, agent enrollment).
// Synthetic data only; no real credentials.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/agent_provisioning.dart';
import 'package:nohut_falafel_desktop/cloud_account_link_plan.dart';
import 'package:nohut_falafel_desktop/cloud_invite_dispatch_guard.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:nohut_falafel_desktop/supabase_agent_transport.dart';

import 'package:nohut_falafel_desktop/local_accounts.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/staff_cloud_invite_service.dart';

import 'support/synthetic_agent_secrets.dart';

const restaurant = '10000000-0000-4000-8000-000000000001';
const epoch = '20000000-0000-4000-8000-000000000002';
const key = 'sb_publishable_synthetic_test_key_000000';
const goodTicket = 'SyntheticTicket_0123456789abcd';

String jwt(String aal) {
  String b(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${b({'alg': 'none'})}.${b({'aal': aal, 'sub': 'u'})}.sig';
}

class FakeSupabase {
  late HttpServer server;
  final calls = <String>[];
  final bodies = <String>[]; // everything the client sent (to prove no secret leaks)
  bool hasTotp = true, aal1OnVerify = false, loseRegisterAck = false, wrongRestaurant = false;
  int inviteCalls = 0;
  int checkpointSeq = 51;
  List<Object?> cloudAccounts = [], cloudInvites = [];
  bool malformedInviteList = false;
  bool loseInviteAck = false, wrongInviteIdentity = false, firstLinkUnavailable = false;
  int legacyInviteCalls = 0;
  bool oldOwnerSessionUnavailable = false;
  bool unsafeInspectRetry = false, inspectLeaksField = false;
  int inspectCalls = 0;
  int renewCalls=0;
  bool loseRenewAck=false;
  String currentInviteId='60000000-0000-4000-8000-000000000006';
  int qrPadding = 0;
  bool pendingTotp = false;
  final consumedTickets = <String>{};
  String? registeredDevice, enrolledTokenSha, loggedOut;
  int enrollCalls = 0, factorEnrollCalls = 0, factorDeleteCalls = 0;

  Future<void> start() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((req) async {
      final text = await utf8.decoder.bind(req).join();
      bodies.add(text);
      final body = text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Map<String, dynamic>;
      final path = req.uri.path;
      calls.add('${req.method} $path');
      Future<void> reply(int code, Object? json) async {
        req.response.statusCode = code;
        req.response.headers.contentType = ContentType.json;
        if (json != null) req.response.write(jsonEncode(json));
        await req.response.close();
      }

      final bearer = (req.headers.value('authorization') ?? '').replaceFirst('Bearer ', '');
      final aal = bearer.contains('.') ? (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(bearer.split('.')[1])))) as Map)['aal'] : null;
      if (path == '/auth/v1/token') {
        if (body['email'] == 'sahip@users.nohut.invalid' && body['password'] == 'dogru-sifre-123') {
          return reply(200, {
            'access_token': jwt('aal1'),
            'refresh_token': 'rt-secret',
            'user': {'factors': hasTotp ? [{'id': 'f1', 'factor_type': 'totp', 'status': 'verified'}] : []},
          });
        }
        return reply(400, {'error': 'invalid_grant'});
      }
      if (path == '/auth/v1/user') {
        if (aal != 'aal1' && aal != 'aal2') return reply(401, {});
        return reply(200, {'factors': [
          if (hasTotp) {'id': 'f1', 'factor_type': 'totp', 'status': 'verified'},
          if (pendingTotp) {'id': 'f1', 'factor_type': 'totp', 'status': 'unverified', 'friendly_name': 'Nohut POS Cloud'},
          {'id': 'unrelated', 'factor_type': 'totp', 'status': 'unverified', 'friendly_name': 'Other app'},
        ]});
      }
      if (path == '/auth/v1/factors' && req.method == 'POST') {
        if (aal != 'aal1' || body['factor_type'] != 'totp') return reply(403, {});
        factorEnrollCalls++;
        if (pendingTotp) return reply(422, {'code': 'factor_name_conflict'});
        pendingTotp = true;
        return reply(200, {'id': 'f1', 'totp': {'uri': 'otpauth://totp/Synthetic?secret=TESTONLY',
          'qr_code': List.filled(qrPadding, 'x').join()}});
      }
      if (path == '/auth/v1/factors/f1' && req.method == 'DELETE') {
        factorDeleteCalls++;
        pendingTotp = false;
        return reply(200, {});
      }
      if (path == '/auth/v1/factors/f1/challenge') return reply(200, {'id': 'c1'});
      if (path == '/auth/v1/factors/f1/verify') {
        if (body['code'] == '123456' && body['challenge_id'] == 'c1') {
          if (!aal1OnVerify) { hasTotp = true; pendingTotp = false; }
          return reply(200, {'access_token': jwt(aal1OnVerify ? 'aal1' : 'aal2')});
        }
        return reply(400, {'error': 'bad_code'});
      }
      if (path == '/auth/v1/logout') {
        loggedOut = bearer;
        return reply(204, null);
      }
      if (path == '/rest/v1/rpc/nohut_agent_checkpoint') {
        final token = body['p_token'];
        if (token is! String || hash.sha256.convert(utf8.encode(token)).toString() != enrolledTokenSha) {
          return reply(403, {});
        }
        return reply(200, {'last_acked_seq': checkpointSeq, 'last_acked_revision': 8394});
      }
      if (aal != 'aal2') return reply(403, {});
      if (path == '/rest/v1/rpc/nohut_windows_owner_session') {
        if (oldOwnerSessionUnavailable) return reply(200, {'status': 'session_revoked'});
        if (registeredDevice != body['p_device_id']) return reply(200, {'status': 'device_revoked'});
        return reply(200, {
          'status': 'ok', 'user_id': '30000000-0000-4000-8000-000000000003', 'session_id': '40000000-0000-4000-8000-000000000004',
          'device_id': registeredDevice, 'restaurant_id': wrongRestaurant ? '99999999-0000-4000-8000-000000000009' : restaurant,
          'aal': 'aal2', 'permission_version': 1,
        });
      }
      if (path == '/rest/v1/rpc/nohut_verify_existing_staff_first_link_owner') {
        final token = body['p_agent_token'];
        if (token is! String ||
            hash.sha256.convert(utf8.encode(token)).toString() != enrolledTokenSha ||
            registeredDevice != body['p_windows_device_id']) {
          return reply(403, {});
        }
        return reply(200, {
          'status': 'ok', 'aal': 'aal2', 'device_id': registeredDevice,
          'restaurant_id': wrongRestaurant ? '99999999-0000-4000-8000-000000000009' : restaurant,
        });
      }
      if (path == '/rest/v1/rpc/nohut_admin_users') {
        return reply(200, cloudAccounts);
      }
      if (path == '/rest/v1/rpc/nohut_list_cloud_activation_invites') {
        return reply(200, malformedInviteList ? {'unexpected': true} : cloudInvites);
      }
      if (path == '/rest/v1/rpc/nohut_inspect_existing_staff_first_link') {
        inspectCalls++;
        final token = body['p_agent_token'];
        if (token is! String ||
            hash.sha256.convert(utf8.encode(token)).toString() != enrolledTokenSha ||
            body['p_windows_device_id'] != registeredDevice) return reply(403, {});
        return reply(200, {
          'status': cloudInvites.isEmpty ? 'not_found' : 'pending',
          'restaurant_id': wrongRestaurant ? '99999999-0000-4000-8000-000000000009' : restaurant,
          'username': body['p_username'],
          'pos_employee_id': body['p_pos_employee_id'],
          'retry_allowed': unsafeInspectRetry,
          if (inspectLeaksField) 'code': 'TESTXX',
        });
      }
      if (path == '/rest/v1/rpc/nohut_preview_existing_staff_invite_renewal' ||
          path == '/rest/v1/rpc/nohut_renew_existing_staff_first_link') {
        final token=body['p_agent_token'];
        if(token is! String||hash.sha256.convert(utf8.encode(token)).toString()!=enrolledTokenSha||
          body['p_windows_device_id']!=registeredDevice) return reply(403,{});
        if(path.endsWith('renewal')) return reply(200,{
          'status':'confirmation_required','restaurant_id':restaurant,
          'username':body['p_username'],'pos_employee_id':body['p_pos_employee_id'],
          'expected_invite_id':currentInviteId,'invite_state':'pending','retry_allowed':false,
        });
        renewCalls++;
        if(body['p_expected_invite_id']!=currentInviteId||body['p_confirm']!=true||
          body['p_expected_seq']!=checkpointSeq||body['p_expected_revision']!=8394) return reply(409,{});
        currentInviteId='70000000-0000-4000-8000-000000000007';
        if(loseRenewAck)return reply(503,{});
        return reply(200,{'invite_id':currentInviteId,'username':body['p_username'],
          'pos_employee_id':body['p_pos_employee_id'],'role_template':body['p_role_template'],
          'code':'C2D3E4','expires_at':DateTime.now().toUtc().add(const Duration(hours:72)).toIso8601String()});
      }
      if (path == '/rest/v1/rpc/nohut_issue_cloud_activation_invite') {
        legacyInviteCalls++;
        return reply(403, {});
      }
      if (path == '/rest/v1/rpc/nohut_issue_existing_staff_first_link') {
        inviteCalls++;
        if (firstLinkUnavailable) return reply(404, {});
        final token = body['p_agent_token'];
        if (token is! String ||
            hash.sha256.convert(utf8.encode(token)).toString() != enrolledTokenSha ||
            body['p_windows_device_id'] != registeredDevice ||
            body['p_expected_seq'] != checkpointSeq ||
            body['p_expected_revision'] != 8394 ||
            body.containsKey('p_expires_hours')) {
          return reply(403, {});
        }
        if (loseInviteAck) {
          // Simulate a committed invitation whose response was lost.
          cloudInvites.add({'username': body['p_username'],
            'pos_employee_id': body['p_pos_employee_id'], 'status': 'pending'});
          return reply(503, {});
        }
        return reply(200, {
          'invite_id': '60000000-0000-4000-8000-000000000006',
          'username': body['p_username'],
          'pos_employee_id': wrongInviteIdentity ? 999 : body['p_pos_employee_id'],
          'role_template': body['p_role_template'],
          'code': 'A1B2C3',
          'expires_at': DateTime.now().toUtc().add(const Duration(hours: 72)).toIso8601String(),
        });
      }
      if (path == '/rest/v1/rpc/nohut_register_windows_device') {
        if (body['p_ticket'] != goodTicket || consumedTickets.contains(body['p_ticket'])) return reply(403, {'code': '42501'});
        consumedTickets.add(body['p_ticket'] as String);
        registeredDevice = body['p_device_id'] as String;
        if (loseRegisterAck) {
          loseRegisterAck = false;
          return reply(503, null);
        }
        return reply(204, null);
      }
      if (path == '/rest/v1/rpc/nohut_enroll_agent') {
        enrollCalls++;
        enrolledTokenSha = body['p_token_sha256'] as String;
        return reply(200, {
          'status': 'enrolled', 'agent_id': '50000000-0000-4000-8000-000000000005', 'restaurant_id': restaurant,
          'authority_epoch': epoch, 'windows_device_id': registeredDevice,
          'expires_at': DateTime.now().toUtc().add(const Duration(days: 30)).toIso8601String(), 'schema_version': 1,
        });
      }
      return reply(404, {});
    });
  }

  String get url => 'http://127.0.0.1:${server.port}';
  Future<void> stop() => server.close(force: true);
}

class MemState implements ProvisioningState {
  String? id;
  int saves = 0;
  @override
  Future<String?> deviceId() async => id;
  @override
  Future<void> saveDeviceId(String v) async {
    saves++;
    id = v;
  }
}

void main() {
  late FakeSupabase cloud;
  late SyntheticAgentSecrets secrets;
  late MemState state;
  late Database inviteDb;

  SetupBundle bundle({String ticket = goodTicket}) => SetupBundle.parse(
        jsonEncode({'v': 1, 'restaurant': restaurant, 'epoch': epoch, 'ticket': ticket}),
        defaultUrl: cloud.url,
        defaultKey: key,
        allowLoopbackHttpForTests: true,
      );

  AgentProvisioner provisioner() => AgentProvisioner(secrets: secrets, state: state, allowLoopbackHttpForTests: true, timeout: const Duration(seconds: 5));

  Future<AgentCredentials> run({String password = 'dogru-sifre-123', String code = '123456', SetupBundle? b}) => provisioner().provision(
        bundle: b ?? bundle(), email: 'sahip@users.nohut.invalid', password: password, totpCode: code);

  setUp(() async {
    cloud = FakeSupabase();
    await cloud.start();
    secrets = SyntheticAgentSecrets();
    state = MemState();
    inviteDb = sqlite3.openInMemory();
    createSyncTables(inviteDb);
    setSyncState(inviteDb, 'authority_epoch', epoch.replaceAll('-', ''));
    setSyncState(inviteDb, 'outbox_enabled', '1');
    setSyncState(inviteDb, 'initial_sync_state', 'active');
    setSyncState(inviteDb, 'last_acked_seq', '51');
    setSyncState(inviteDb, 'last_acked_revision', '8394');
  });
  tearDown(() async {
    inviteDb.dispose();
    await cloud.stop();
  });

  Future<bool> enroll(Future<String?> Function(String) prompt, {Future<bool> Function()? restart}) async {
    final p = provisioner();
    try {
      return await p.enrollOwnerTotp(base: Uri.parse(cloud.url), publishableKey: key,
          email: 'sahip@users.nohut.invalid', password: 'dogru-sifre-123', promptCode: prompt,
          confirmRestartPending: restart);
    } finally {
      p.close();
    }
  }

  test('enroll cloud TOTP without a ticket, then provision same provider account', () async {
    cloud.hasTotp = false;
    expect(await enroll((uri) async {
      expect(uri, startsWith('otpauth://totp/'));
      return '123456';
    }), isTrue);
    expect(cloud.factorEnrollCalls, 1);
    expect(cloud.hasTotp, isTrue);
    expect(cloud.loggedOut, jwt('aal2'));
    expect(secrets.persisted, isNull);
    expect(state.id, isNull);
    expect(cloud.registeredDevice, isNull);
    expect((await run()).restaurantId, restaurant);
  });

  test('large legitimate MFA QR response succeeds without rendering provider SVG', () async {
    cloud.hasTotp = false;
    cloud.qrPadding = 600000;
    expect(await enroll((uri) async {
      expect(uri, 'otpauth://totp/Synthetic?secret=TESTONLY');
      return '123456';
    }), isTrue);
    expect(cloud.hasTotp, isTrue);
    expect(secrets.persisted, isNull);
  });

  test('oversized QR is still bounded and leaves a pending factor without credentials', () async {
    cloud.hasTotp = false;
    cloud.qrPadding = 2100000;
    await expectLater(enroll((_) async => throw StateError('unexpected QR')),
      throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'mfa_enroll_response_too_large')));
    expect(cloud.pendingTotp, isTrue);
    expect(secrets.persisted, isNull);
    expect(cloud.registeredDevice, isNull);
  });

  test('interrupted named factor needs explicit restart consent; unrelated factor untouched', () async {
    cloud.hasTotp = false;
    cloud.pendingTotp = true;
    await expectLater(enroll((_) async => '123456', restart: () async => false),
      throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'mfa_pending_enrollment')));
    expect(cloud.factorDeleteCalls, 0);
    expect(cloud.factorEnrollCalls, 0);
    expect(await enroll((_) async => '123456', restart: () async => true), isTrue);
    expect(cloud.factorDeleteCalls, 1);
    expect(cloud.factorEnrollCalls, 1);
    expect(cloud.calls, isNot(contains('DELETE /auth/v1/factors/unrelated')));
    expect(secrets.persisted, isNull);
  });

  test('existing verified factor is not replaced and no QR is shown', () async {
    expect(await enroll((_) async => throw StateError('unexpected QR')), isFalse);
    expect(cloud.factorEnrollCalls, 0);
    expect(cloud.loggedOut, jwt('aal1'));
    expect(secrets.persisted, isNull);
  });

  test('cancel removes only newly created unverified factor, closes session', () async {
    cloud.hasTotp = false;
    await expectLater(enroll((_) async => null),
        throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'mfa_enrollment_cancelled')));
    expect(cloud.factorDeleteCalls, 1);
    expect(cloud.hasTotp, isFalse);
    expect(cloud.loggedOut, jwt('aal1'));
    expect(secrets.persisted, isNull);
  });

  test('a rejected verification cannot register a device or store a token', () async {
    cloud.hasTotp = false;
    await expectLater(enroll((_) async => '000000'),
        throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'mfa_rejected')));
    expect(cloud.hasTotp, isFalse);
    expect(cloud.loggedOut, jwt('aal1'));
    expect(cloud.registeredDevice, isNull);
    expect(secrets.persisted, isNull);
  });

  test('happy path: password + TOTP + ticket → scoped agent token stored; owner session signed out', () async {
    final creds = await run();
    expect(creds.restaurantId, restaurant);
    expect(creds.authorityEpoch, epoch);
    expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(creds.token), true);
    // The server only ever saw the SHA-256 of the agent token.
    expect(cloud.enrolledTokenSha, hash.sha256.convert(utf8.encode(creds.token)).toString());
    expect(cloud.bodies.any((b) => b.contains(creds.token)), false);
    expect(secrets.persisted!['token'], creds.token);
    expect(cloud.loggedOut, isNotNull, reason: 'the owner session must be closed after setup');
    expect(state.id, isNotNull);
    expect(cloud.calls.where((c) => c.contains('factors') ).length, 2);
  });

  test('nothing sensitive is stored: no password, TOTP code, refresh token or owner JWT in the vault', () async {
    await run();
    final stored = jsonEncode(secrets.persisted);
    for (final secret in ['dogru-sifre-123', '123456', 'rt-secret', jwt('aal1'), jwt('aal2'), goodTicket]) {
      expect(stored.contains(secret), false, reason: 'vault must not contain $secret');
    }
    expect(jsonEncode(state.id).contains('dogru'), false);
  });

  test('wrong password, missing TOTP factor and wrong code are refused with distinct codes; nothing is stored', () async {
    await expectLater(run(password: 'yanlis-sifre-1'), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'credentials_rejected')));
    cloud.hasTotp = false;
    await expectLater(run(), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'mfa_not_enrolled')));
    cloud.hasTotp = true;
    await expectLater(run(code: '000000'), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'mfa_rejected')));
    await expectLater(run(code: '12'), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'mfa_rejected')));
    cloud.aal1OnVerify = true; // a token that did not reach aal2 is never accepted
    await expectLater(run(), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'mfa_rejected')));
    expect(secrets.persisted, isNull);
    expect(cloud.enrollCalls, 0);
    expect(cloud.registeredDevice, isNull);
  });

  test('a used or wrong ticket cannot register a PC', () async {
    await expectLater(run(b: bundle(ticket: 'WrongTicket_0123456789abcdef')), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'ticket_rejected')));
    expect(cloud.enrollCalls, 0);
    await run(); // consumes the good ticket
    state = MemState(); // another PC tries the same ticket
    await expectLater(run(), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'ticket_rejected')));
  });

  test('an owner of another restaurant is refused', () async {
    cloud.wrongRestaurant = true;
    await expectLater(run(), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'restaurant_mismatch')));
    expect(cloud.enrollCalls, 0);
    expect(secrets.persisted, isNull);
  });

  test('a lost registration acknowledgement is safe to retry with the same device id', () async {
    cloud.loseRegisterAck = true;
    await expectLater(run(), throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'network')));
    final device = state.id;
    expect(device, isNotNull);
    final creds = await run(); // same ticket is consumed, but this PC is already registered
    expect(state.id, device);
    expect(creds.token.length, 64);
    expect(cloud.enrollCalls, 1);
  });

  test('no connectivity is reported as a network problem', () async {
    final b = bundle();
    await cloud.stop();
    await expectLater(
        provisioner().provision(bundle: b, email: 'sahip@users.nohut.invalid', password: 'dogru-sifre-123', totpCode: '123456'),
        throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', 'network')));
    cloud = FakeSupabase()..server = await HttpServer.bind('127.0.0.1', 0); // so tearDown has a server to close
  });

  CloudAccountLinkPlan staffPlan({List<String> grants = const ['orders.create', 'shifts.self'], String userId = 'local-staff'}) {
    final user = <String, dynamic>{
      'userId': userId, 'username': 'sample1', 'employeeId': 12,
      'role': 'Personel', 'active': true, 'isOwner': false, 'grants': grants,
    };
    return CloudAccountLinkPlan.prepare(user: user, users: [user],
      employees: [{'id': 12, 'active': true}]);
  }

  Future<({String code, DateTime expiresAt})> invite(AgentCredentials agent, {
    CloudAccountLinkPlan Function()? revalidate, String totp = '123456',
  }) async {
    final p = provisioner();
    try {
      return await p.issueExistingStaffCloudInvite(agent: agent, plan: staffPlan(),
        guard: CloudInviteDispatchGuard(inviteDb),
        revalidate: revalidate ?? () => staffPlan(), email: 'sahip@users.nohut.invalid',
        password: 'dogru-sifre-123', totpCode: totp);
    } finally {
      p.close();
    }
  }
  Matcher inviteFailure(String code) => throwsA(isA<ProvisioningException>().having((e) => e.code, 'code', code));

  test('existing staff invitation preserves exact grants and local vault; signs out owner', () async {
    final agent = await run();
    final vaultBefore = jsonEncode(secrets.persisted);
    cloud.oldOwnerSessionUnavailable = true;
    final callsBefore = cloud.calls.length;
    final result = await invite(agent);
    expect(cloud.calls.skip(callsBefore).any((c) => c.contains('nohut_windows_owner_session')), isFalse);
    expect(result.code, 'A1B2C3');
    expect(cloud.inviteCalls, 1);
    final sent = cloud.bodies.map((b) => b.isEmpty ? {} : jsonDecode(b))
        .whereType<Map>().singleWhere((b) => b.containsKey('p_grants'));
    expect(sent, {
      ...(staffPlan().invitationArgs()..remove('p_expires_hours')),
      'p_agent_token': agent.token,
      'p_windows_device_id': state.id,
      'p_expected_seq': 51,
      'p_expected_revision': 8394,
    });
    expect(cloud.legacyInviteCalls, 0);
    expect(CloudInviteDispatchGuard(inviteDb).status(12), 'issued');
    await expectLater(invite(agent), inviteFailure('cloud_invite_reconciliation_required'));
    expect(cloud.inviteCalls, 1);
    expect(jsonEncode(secrets.persisted), vaultBefore);
    expect(cloud.loggedOut, jwt('aal2'));
  });

  test('staff invitation blocked on wrong restaurant, MFA, unregistered device or stale grants', () async {
    final agent = await run();
    cloud.wrongRestaurant = true;
    await expectLater(invite(agent), inviteFailure('restaurant_mismatch'));
    cloud.wrongRestaurant = false;
    await expectLater(invite(agent, totp: '000000'), inviteFailure('mfa_rejected'));
    await expectLater(invite(agent, revalidate: () => staffPlan(grants: [])),
      inviteFailure('cloud_link_stale'));
    await expectLater(invite(agent, revalidate: () => staffPlan(userId: 'replacement')),
      inviteFailure('cloud_link_stale'));
    final device = state.id;
    state.id = null;
    await expectLater(invite(agent), inviteFailure('not_owner_or_mfa'));
    state.id = device;
    cloud.registeredDevice = null;
    await expectLater(invite(agent), inviteFailure('not_owner_or_mfa'));
    expect(cloud.inviteCalls, 0);
    expect(cloud.enrollCalls, 1);
  });

  test('existing account or invite blocks first-link dispatch without changing local reservation', () async {
    final agent = await run();
    cloud.cloudAccounts = [{'username': 'other', 'employee_id': 12, 'active': false}];
    await expectLater(invite(agent), inviteFailure('cloud_invite_reconciliation_required'));
    cloud.cloudAccounts = [{'username': 'sample1', 'employee_id': 99}];
    await expectLater(invite(agent), inviteFailure('cloud_invite_reconciliation_required'));
    cloud.cloudAccounts = [];
    cloud.cloudInvites = [{'username': 'other', 'pos_employee_id': 12, 'status': 'revoked'}];
    await expectLater(invite(agent), inviteFailure('cloud_invite_reconciliation_required'));
    cloud.cloudInvites = [{'username': 'sample1', 'pos_employee_id': 99, 'status': 'pending'}];
    await expectLater(invite(agent), inviteFailure('cloud_invite_reconciliation_required'));
    cloud.cloudInvites = [];
    cloud.malformedInviteList = true;
    await expectLater(invite(agent), inviteFailure('cloud_invite_reconciliation_required'));
    expect(cloud.inviteCalls, 0);
    expect(CloudInviteDispatchGuard(inviteDb).status(12), isNull);
  });

  test('sync checkpoint mismatch refuses without dispatch', () async {
    final agent = await run();
    cloud.checkpointSeq = 50;
    await expectLater(invite(agent), inviteFailure('cloud_sync_not_ready'));
    expect(cloud.inviteCalls, 0);
    expect(CloudInviteDispatchGuard(inviteDb).status(12), isNull);
  });

  test('missing guarded first-link endpoint fails closed without legacy fallback', () async {
    final agent = await run();
    cloud.firstLinkUnavailable = true;
    await expectLater(invite(agent), inviteFailure('cloud_invite_refused'));
    expect(cloud.inviteCalls, 1);
    expect(cloud.legacyInviteCalls, 0);
    expect(CloudInviteDispatchGuard(inviteDb).status(12), 'dispatch_started');
  });

  test('lost invitation response blocks even a later manual second issuance', () async {
    final agent = await run();
    cloud.loseInviteAck = true;
    await expectLater(invite(agent), inviteFailure('cloud_invite_outcome_unknown'));
    expect(cloud.inviteCalls, 1);
    cloud.loseInviteAck = false;
    expect(CloudInviteDispatchGuard(inviteDb).status(12), 'dispatch_started');
    await expectLater(invite(agent), inviteFailure('cloud_invite_reconciliation_required'));
    expect(cloud.inviteCalls, 1);
  });

  test('fresh MFA inspection reads committed lost invite without clearing guard or reissuing', () async {
    final agent = await run();
    final p = provisioner();
    Future<String> inspect() => p.inspectExistingStaffCloudInvite(agent:agent,
      plan:staffPlan(),email:'sahip@users.nohut.invalid',password:'dogru-sifre-123',totpCode:'123456');
    try {
      expect(await inspect(),'not_found');
      expect(cloud.inviteCalls,0);
      cloud.loseInviteAck=true;
      await expectLater(invite(agent),inviteFailure('cloud_invite_outcome_unknown'));
      expect(await inspect(),'pending');
      expect(CloudInviteDispatchGuard(inviteDb).status(12),'dispatch_started');
      cloud.unsafeInspectRetry=true;
      await expectLater(inspect(),inviteFailure('cloud_invite_reconciliation_required'));
      cloud.unsafeInspectRetry=false;
      cloud.inspectLeaksField=true;
      await expectLater(inspect(),inviteFailure('cloud_invite_reconciliation_required'));
      cloud.inspectLeaksField=false;
      cloud.wrongRestaurant=true;
      await expectLater(inspect(),inviteFailure('cloud_invite_reconciliation_required'));
      expect(cloud.inviteCalls,1);
      expect(cloud.legacyInviteCalls,0);
      expect(cloud.loggedOut,jwt('aal2'));
      expect(CloudInviteDispatchGuard(inviteDb).status(12),'dispatch_started');
    } finally { p.close(); }
  });

  test('composed service preserves local login and refuses reissue after committed lost response and restart', () async {
    final agent = await run();
    final dir = Directory.systemTemp.createTempSync('nohut-staff-compose-');
    final dbPath = '${dir.path}/synthetic.sqlite3';
    debugSeedEmployees = [{'id':12,'name':'Synthetic Staff','active':true,
      'role':'Personel','payType':'Saatlik','hourlyRate':100}];
    final store = PosStore(databaseFile:dbPath);
    debugSeedEmployees = null;
    var closed = false;
    PosStore? reopened;
    try {
      final auth = LocalAuth(store.authDatabase,iterations:1000);
      await auth.createUser(username:'synthetic_owner',password:'owner-pass-1',
        role:'Yönetici',isOwner:true);
      final staffId=await auth.createUser(username:'sample1',password:'staff-pass-1',
        role:'Personel',employeeId:12);
      final login = await auth.login(username:'sample1',password:'staff-pass-1',
        deviceId:'synthetic-phone-0001',client:'personel');
      final db = store.authDatabase;
      setSyncState(db,'authority_epoch',epoch.replaceAll('-',''));
      setSyncState(db,'outbox_enabled','1');
      setSyncState(db,'initial_sync_state','active');
      setSyncState(db,'last_acked_seq','51');
      setSyncState(db,'last_acked_revision','8394');
      final user = auth.users().singleWhere((u)=>u['userId']==staffId);
      final plan = CloudAccountLinkPlan.prepare(user:user,users:auth.users(),
        employees:asMaps(store.read().data['employees']));
      var loads = 0;
      var ready = false;
      final issuer = composeStaffCloudInviteIssuer(store:store,auth:auth,
        authorityReady:()=>ready,loadAgent:() async {loads++;return agent;},
        createProvisioner:provisioner);
      Future<({String code,DateTime expiresAt})> submit() => issuer(plan:plan,
        revalidate:()=>plan,email:'sahip@users.nohut.invalid',
        password:'dogru-sifre-123',totpCode:'123456');
      await expectLater(submit(),inviteFailure('cloud_sync_not_ready'));
      expect(loads,0);
      ready=true;
      cloud.loseInviteAck=true;
      await expectLater(submit(),inviteFailure('cloud_invite_outcome_unknown'));
      expect(cloud.inviteCalls,1);
      expect(cloud.cloudInvites,hasLength(1));
      expect(CloudInviteDispatchGuard(db).status(12),'dispatch_started');
      expect(auth.check(login.token,'personel').status,'ok');
      expect(auth.users().singleWhere((u)=>u['userId']==staffId)['grants'],user['grants']);
      expect(auth.users().where((u)=>u['isOwner']==true),hasLength(1));
      store.dispose();
      closed=true;
      reopened=PosStore(databaseFile:dbPath);
      final restoredAuth=LocalAuth(reopened.authDatabase,iterations:1000);
      final afterRestart=composeStaffCloudInviteIssuer(store:reopened,auth:restoredAuth,
        authorityReady:()=>true,loadAgent:() async {loads++;return agent;},
        createProvisioner:provisioner);
      cloud.loseInviteAck=false;
      await expectLater(afterRestart(plan:plan,revalidate:()=>plan,
        email:'sahip@users.nohut.invalid',password:'dogru-sifre-123',totpCode:'123456'),
        inviteFailure('cloud_invite_reconciliation_required'));
      expect(cloud.inviteCalls,1);
      expect(cloud.legacyInviteCalls,0);
      expect(cloud.cloudInvites,hasLength(1));
      expect(loads,1);
    } finally {
      debugSeedEmployees=null;
      if (!closed) store.dispose();
      reopened?.dispose();
      dir.deleteSync(recursive:true);
    }
  });

  test('renewal preview binds exact generation and lost renewal ACK blocks repeat', () async {
    final agent=await run();
    await invite(agent);
    final p=provisioner();
    final guard=CloudInviteDispatchGuard(inviteDb);
    try{
      final preview=await p.previewExistingStaffInviteRenewal(agent:agent,plan:staffPlan(),
        email:'sahip@users.nohut.invalid',password:'dogru-sifre-123',totpCode:'123456');
      expect(preview.state,'pending');
      Future<({String code,DateTime expiresAt})> renew(bool confirmed)=>p.renewExistingStaffCloudInvite(
        agent:agent,plan:staffPlan(),revalidate:()=>staffPlan(),guard:guard,
        expectedInviteId:preview.inviteId,confirmed:confirmed,
        email:'sahip@users.nohut.invalid',password:'dogru-sifre-123',totpCode:'123456');
      await expectLater(renew(false),inviteFailure('cloud_invite_reconciliation_required'));
      expect(cloud.renewCalls,0);
      cloud.loseRenewAck=true;
      await expectLater(renew(true),inviteFailure('cloud_invite_outcome_unknown'));
      expect(guard.renewalStatus(12,preview.inviteId),'dispatch_started');
      await expectLater(renew(true),inviteFailure('cloud_invite_reconciliation_required'));
      expect(cloud.renewCalls,1);
      expect(cloud.legacyInviteCalls,0);
      expect(guard.status(12),'issued');
    }finally{p.close();}
  });

  group('setup bundle', () {
    test('requires https in production and valid ids', () {
      String b({String url = 'https://abcdefgh.supabase.co', String ticket = goodTicket, String r = restaurant}) =>
          jsonEncode({'v': 1, 'url': url, 'key': key, 'restaurant': r, 'epoch': epoch, 'ticket': ticket});
      expect(SetupBundle.parse(b()).url.host, 'abcdefgh.supabase.co');
      for (final bad in [b(url: 'http://abcdefgh.supabase.co'), b(url: 'https://u:p@x.supabase.co'), b(ticket: 'short'), b(r: 'not-a-uuid'), 'not json', '{"v":2}']) {
        expect(() => SetupBundle.parse(bad), throwsA(isA<ProvisioningException>()), reason: bad);
      }
      // A privileged key must never be accepted as the project key.
      expect(() => SetupBundle.parse(jsonEncode({'v': 1, 'url': 'https://abcdefgh.supabase.co', 'key': 'sb_secret_abcdefghijklmnopqrstuvwxyz', 'restaurant': restaurant, 'epoch': epoch, 'ticket': goodTicket})),
          throwsA(isA<ProvisioningException>()));
    });
    test('Turkish messages exist for every refusal code', () {
      for (final c in ['bundle_invalid', 'credentials_rejected', 'mfa_not_enrolled', 'mfa_rejected', 'not_owner_or_mfa', 'ticket_rejected', 'restaurant_mismatch', 'network']) {
        expect(provisioningMessage(ProvisioningException(c)), isNot(contains('Kurulum tamamlanamadı')), reason: c);
      }
    });
  });
}
