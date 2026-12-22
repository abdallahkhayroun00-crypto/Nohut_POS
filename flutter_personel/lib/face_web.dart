import 'dart:js_interop';

@JS('nohutFace')
external _Face? get _face;

extension type _Face._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> supported();
  external bool has(String user);
  external JSPromise<JSBoolean> enable(String user, String pin);
  external JSPromise<JSString?> open(String user);
  external JSPromise<JSBoolean> follow(String oldUser, String newUser, String pin);
  external void forget(String user);
}

Future<bool> faceSupported() async => _face != null && (await _face!.supported().toDart).toDart;
bool faceHas(String user) => _face?.has(user) ?? false;
Future<bool> faceEnable(String user, String pin) async => (await _face!.enable(user, pin).toDart).toDart;
Future<String?> faceOpen(String user) async => (await _face!.open(user).toDart)?.toDart;
Future<bool> faceFollow(String oldUser, String newUser, String pin) async =>
    (await _face!.follow(oldUser, newUser, pin).toDart).toDart;
void faceForget(String user) => _face?.forget(user);
