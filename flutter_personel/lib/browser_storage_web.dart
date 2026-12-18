import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:web/web.dart' as web;

/// On an insecure origin (restaurant Wi-Fi http address) WebCrypto is missing,
/// so values go to this origin's localStorage instead.
void useBrowserStorageIfNeeded() {
  if (web.window.isSecureContext) return;
  FlutterSecureStoragePlatform.instance = PlainBrowserStorage();
}

class PlainBrowserStorage extends FlutterSecureStoragePlatform {
  static const _prefix = 'nohut.';
  web.Storage get _s => web.window.localStorage;

  @override
  Future<bool> containsKey({required String key, required Map<String, String> options}) async =>
      _s.getItem('$_prefix$key') != null;

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async =>
      _s.removeItem('$_prefix$key');

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    for (final k in _keys()) {
      _s.removeItem(k);
    }
  }

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async =>
      _s.getItem('$_prefix$key');

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) async => {
        for (final k in _keys()) k.substring(_prefix.length): _s.getItem(k) ?? '',
      };

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async =>
      _s.setItem('$_prefix$key', value);

  List<String> _keys() => [
        for (var i = 0; i < _s.length; i++)
          if (_s.key(i) case final k? when k.startsWith(_prefix)) k,
      ];
}
