import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/services.dart';

const _channel = MethodChannel('nohut/files');

/// The address of the saved file, for [openSaved].
Future<String?> saveFile(String name, Uint8List bytes, String mime) async {
  if (!Platform.isAndroid) return null;
  try {
    return await _channel.invokeMethod<String>('save', {'name': name, 'bytes': bytes, 'mime': mime});
  } catch (_) {
    return null;
  }
}

/// Shows a saved file in the phone's own viewer; false when there is none.
Future<bool> openSaved(String address, String mime) async {
  try {
    return await _channel.invokeMethod<bool>('open', {'uri': address, 'mime': mime}) ?? false;
  } catch (_) {
    return false;
  }
}
