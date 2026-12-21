// Temporary diagnostic (not shipped): does a dart:io client reach the BFF
// like the APK does? Read-only calls only (check, unlock without cookie).
import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  for (final base in ['https://nohut-personel.pages.dev', 'https://nohut-yonetici.pages.dev']) {
    for (final action in ['check', 'unlock']) {
      final c = HttpClient();
      try {
        final r = await c.postUrl(Uri.parse('$base/api/auth/$action'));
        r.headers.set('Content-Type', 'application/json; charset=utf-8');
        r.headers.set('Origin', Uri.parse(base).origin);
        r.write(jsonEncode({'deviceId': '2b1c9e0a-5d0f-4a4e-9b51-3f2d6a7c8e90', 'client': base.contains('yonetici') ? 'yonetici' : 'personel', 'username': 'omer1', 'pin': '48263'}));
        final res = await r.close();
        final body = await res.transform(utf8.decoder).join();
        print('$base $action -> ${res.statusCode} ${res.headers.contentType} ${body.length > 200 ? body.substring(0, 200) : body}');
      } catch (e) {
        print('$base $action -> EXCEPTION ${e.runtimeType}: $e');
      } finally {
        c.close();
      }
    }
  }
}
