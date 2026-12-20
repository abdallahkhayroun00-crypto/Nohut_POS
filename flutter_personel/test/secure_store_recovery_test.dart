// A restored or re-keyed Android store throws on read; the app must wipe it
// and sign in fresh instead of reporting "Sunucuya ulaşılamadı" forever.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_link.dart';

class _Broken extends FlutterSecureStorage {
  _Broken();
  var broken = true, wiped = 0;
  final values = <String, String>{};
  @override
  Future<String?> read({required String key, AppleOptions? iOptions, AndroidOptions? aOptions,
      LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async {
    if (broken) throw Exception('BAD_DECRYPT');
    return values[key];
  }
  @override
  Future<void> write({required String key, required String? value, AppleOptions? iOptions, AndroidOptions? aOptions,
      LinuxOptions? lOptions, WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async {
    if (broken) throw Exception('BAD_DECRYPT');
    if (value == null) { values.remove(key); } else { values[key] = value; }
  }
  @override
  Future<void> deleteAll({AppleOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions,
      WebOptions? webOptions, AppleOptions? mOptions, WindowsOptions? wOptions}) async {
    wiped++;
    broken = false;
    values.clear();
  }
}

void main() {
  test('an unreadable store is wiped and works again', () async {
    final raw = _Broken();
    final store = SecureSessionStore('yonetici', raw);
    expect(await store.read('device'), isNull);
    expect(raw.wiped, 1);
    await store.write('device', 'abc');
    expect(await store.read('device'), 'abc');
  });

  test('a failing write wipes and retries once', () async {
    final raw = _Broken();
    final store = SecureSessionStore('personel', raw);
    await store.write('device', 'xyz');
    expect(raw.wiped, 1);
    expect(await store.read('device'), 'xyz');
  });
}
