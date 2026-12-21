// The APK signs in through Supabase (nohut-auth), the PWA through its own
// Pages origin. Synthetic hosts only.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_session.dart';

class _Mem implements SessionStore {
  final m = <String, String>{};
  @override
  Future<String?> read(String key) async => m[key];
  @override
  Future<void> write(String key, String? value) async => value == null ? m.remove(key) : m[key] = value;
}

CloudSession _s(String base) => CloudSession(base: Uri.parse(base), client: 'yonetici', store: _Mem(),
    newDeviceId: () => '2b1c9e0a-5d0f-4a4e-9b51-3f2d6a7c8e90');

void main() {
  test('Pages origin keeps /api/auth/<action>', () {
    expect(_s('https://nohut-yonetici.pages.dev').authUri('join').toString(), 'https://nohut-yonetici.pages.dev/api/auth/join');
  });
  test('Supabase Edge Function base appends the action', () {
    expect(_s('https://synthetic.supabase.co/functions/v1/nohut-auth').authUri('check').toString(),
        'https://synthetic.supabase.co/functions/v1/nohut-auth/check');
    expect(_s('https://synthetic.supabase.co/functions/v1/nohut-auth/').authUri('join-status').toString(),
        'https://synthetic.supabase.co/functions/v1/nohut-auth/join-status');
  });
}
