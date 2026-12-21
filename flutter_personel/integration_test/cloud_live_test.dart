// Live check on the CI Android emulator (owner 2026-12-21: "test it before"):
// the APK's real sign-in code (CloudSession + dart:io on Android) reaches the
// production sign-in server nohut-auth on Supabase. Read-only calls only:
// the username check and an unlock without a session. Synthetic device id.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/cloud_session.dart';

class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final client in ['personel', 'yonetici']) {
    testWidgets('APK $client reaches nohut-auth on Supabase', (tester) async {
      final config = CloudConfig.fromEnvironment(client);
      expect(config, isNotNull, reason: 'NOHUT_SUPABASE_URL / key must be built in');
      expect(config!.base.host, endsWith('.supabase.co'));
      expect(config.base.path, '/functions/v1/nohut-auth');
      final s = CloudSession(base: config.base, client: client, store: _Mem(),
          newDeviceId: () => '2b1c9e0a-5d0f-4a4e-9b51-3f2d6a7c8e90');
      final check = await tester.runAsync(() => s.check('omer1'));
      // ignore: avoid_print
      print('NOHUT_LIVE $client check=$check failure=$lastCloudFailure');
      expect(check?['status'], 'owner');
      final unlock = await tester.runAsync(() => s.unlock('48263'));
      // ignore: avoid_print
      print('NOHUT_LIVE $client unlock=${unlock is AuthRefused ? '${unlock.code}/${unlock.status}' : unlock}');
      expect(unlock, isA<AuthRefused>());
      expect((unlock as AuthRefused).code, 'auth_required');
    });
  }
}
