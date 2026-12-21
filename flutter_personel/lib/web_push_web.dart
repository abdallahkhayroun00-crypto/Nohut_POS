import 'dart:js_interop';

@JS('nohutPush')
external _Push? get _push;

extension type _Push._(JSObject _) implements JSObject {
  external String state();
  external JSPromise<JSString> ask();
  external JSPromise<JSString> subscribe(String key);
}

/// unsupported | install | default | denied | granted
String webPushState() => _push?.state() ?? 'unsupported';
Future<String> webPushAsk() async => (await _push!.ask().toDart).toDart;
Future<String> webPushSubscribe(String key) async => (await _push!.subscribe(key).toDart).toDart;
