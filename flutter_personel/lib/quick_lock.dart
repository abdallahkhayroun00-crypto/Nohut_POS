/// Face or fingerprint instead of typing the PIN (owner 2026-12-22), switched
/// on in Ayarlar. The phone itself checks the face / finger.
///
/// * iPhone / browser app: the PIN is encrypted with a key that only the
///   phone's passkey gives back after Face ID / Touch ID (`web/face.js`).
/// * APK: the PIN already lives in the Android Keystore; the app opens it only
///   after the system face / fingerprint question.
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import 'cloud_session.dart' show SessionStore;
import 'face_web_stub.dart' if (dart.library.js_interop) 'face_web.dart' as face;
import 'tr.dart' show tr;

abstract interface class QuickLock {
  /// This phone can do it at all.
  Future<bool> supported();
  Future<bool> enabled(String user);
  /// Asks for the face / finger once. False: the person cancelled.
  Future<bool> enable(String user, String pin);
  /// The PIN after a good face / finger; null when cancelled or not possible.
  Future<String?> open(String user);
  /// The PIN or the username changed. False: it had to be switched off.
  Future<bool> follow(String oldUser, String newUser, String pin);
  Future<void> disable(String user);

  static QuickLock forPlatform(SessionStore store, Future<String?> Function() keptPin) =>
      kIsWeb ? BrowserLock() : AndroidLock(store, keptPin);
}

class BrowserLock implements QuickLock {
  @override
  Future<bool> supported() => _safe(face.faceSupported, false);
  @override
  Future<bool> enabled(String user) async => face.faceHas(user);
  @override
  Future<bool> enable(String user, String pin) => face.faceEnable(user, pin);
  @override
  Future<String?> open(String user) => _safe(() => face.faceOpen(user), null);
  @override
  Future<bool> follow(String oldUser, String newUser, String pin) =>
      _safe(() => face.faceFollow(oldUser, newUser, pin), false);
  @override
  Future<void> disable(String user) async => face.faceForget(user);

  static Future<T> _safe<T>(Future<T> Function() run, T otherwise) async {
    try {
      return await run();
    } catch (_) {
      return otherwise;
    }
  }
}

class AndroidLock implements QuickLock {
  AndroidLock(this._store, this._keptPin);
  final SessionStore _store;
  final Future<String?> Function() _keptPin;
  static const channel = MethodChannel('nohut/lock');
  static const _flag = 'quick_lock';

  @override
  Future<bool> supported() async {
    try {
      return await channel.invokeMethod<bool>('supported') == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _confirm() async {
    try {
      return await channel.invokeMethod<bool>('confirm', [tr('Yüzünüz veya parmak iziniz ile açın'), tr('PIN kullan')]) == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> enabled(String user) async => await _store.read(_flag) == user;
  @override
  Future<bool> enable(String user, String pin) async {
    if (!await _confirm()) return false;
    await _store.write(_flag, user);
    return true;
  }

  @override
  Future<String?> open(String user) async => await _confirm() ? await _keptPin() : null;
  @override
  Future<bool> follow(String oldUser, String newUser, String pin) async {
    await _store.write(_flag, newUser);
    return true;
  }

  @override
  Future<void> disable(String user) => _store.write(_flag, null);
}
