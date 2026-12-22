import 'dart:js_interop';

@JS('nohutPush')
external _Push? get _push;

extension type _Push._(JSObject _) implements JSObject {
  external String state();
  external bool ios();
  external JSPromise<JSAny?> test(String title, String body);
  external JSPromise<JSString> ask();
  external JSPromise<JSString> subscribe(String key);
}

/// unsupported | install | default | denied | granted
String webPushState() => _push?.state() ?? 'unsupported';
bool webPushIos() => _push?.ios() ?? false;
Future<void> webPushTest(String title, String body) async => _push!.test(title, body).toDart;
Future<String> webPushAsk() async => (await _push!.ask().toDart).toDart;
Future<String> webPushSubscribe(String key) async => (await _push!.subscribe(key).toDart).toDart;
