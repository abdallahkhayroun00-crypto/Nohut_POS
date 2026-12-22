/// Remembers something for this browser tab only: a page refresh keeps it,
/// closing the tab forgets it. Nothing is kept on Android.
export 'page_token_stub.dart' if (dart.library.js_interop) 'page_token_web.dart';
