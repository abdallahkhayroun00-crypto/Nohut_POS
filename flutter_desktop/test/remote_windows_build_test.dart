import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/remote_windows_supabase.dart';
import 'package:nohut_falafel_desktop/test_build.dart';

void main() {
  test('remote owner configuration is fail-closed and read-only', () {
    const enabled = bool.fromEnvironment('NOHUT_REMOTE_WINDOWS_OWNER');
    const url = String.fromEnvironment('NOHUT_SUPABASE_URL');
    const key = String.fromEnvironment('NOHUT_SUPABASE_PUBLISHABLE_KEY');
    // CI only uses the explicitly synthetic configuration for this test.
    final adapter = configuredRemoteWindowsOwner();
    if (nohutTestBuild || !enabled || !Platform.isWindows ||
        (Platform.environment['APPDATA'] ?? '').isEmpty ||
        url.isEmpty || key.isEmpty) {
      expect(adapter, isNull);
      return;
    }
    expect(url, 'https://synthetic.supabase.co');
    expect(key, 'sb_publishable_synthetic_only');
    expect(adapter, isNotNull);
    expect(adapter!.allowCommands, isFalse);
    expect(adapter.base.host, 'synthetic.supabase.co');
    expect(adapter.vault, isA<DpapiRemoteSessionVault>());
    // Constructing the adapter does not load or save a vault or send HTTP.
  });
}
