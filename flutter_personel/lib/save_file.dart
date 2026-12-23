/// Puts a file where the person finds it: Downloads on Android, the browser's
/// download in the web app. Null when this device cannot (then it is shared).
export 'save_file_stub.dart' if (dart.library.js_interop) 'save_file_web.dart';
