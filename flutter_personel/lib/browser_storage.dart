// Restaurant browser apps are opened over plain http (http://192.168.x.x:8787),
// which is not a "secure context", so the browser hides WebCrypto and
// flutter_secure_storage refuses to work there. This swaps in plain
// localStorage only in that case; Android and https keep the encrypted store.
export 'browser_storage_stub.dart'
    if (dart.library.js_interop) 'browser_storage_web.dart';
