import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

Future<String?> saveFile(String name, Uint8List bytes, String mime) async {
  try {
    final url = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime)));
    final link = web.HTMLAnchorElement()..href = url..download = name;
    web.document.body?.append(link);
    link.click();
    link.remove();
    // Safari reads it after the click.
    Future.delayed(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
    return '';
  } catch (_) {
    return null;
  }
}

/// The browser shows its own download.
Future<bool> openSaved(String address, String mime) async => false;
