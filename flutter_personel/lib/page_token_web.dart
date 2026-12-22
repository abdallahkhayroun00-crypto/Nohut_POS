import 'package:web/web.dart' as web;

String? readPage(String key) {
  try { return web.window.sessionStorage.getItem(key); } catch (_) { return null; }
}

void writePage(String key, String? value) {
  try {
    value == null ? web.window.sessionStorage.removeItem(key) : web.window.sessionStorage.setItem(key, value);
  } catch (_) {/* storage switched off: the page asks for the PIN */}
}
