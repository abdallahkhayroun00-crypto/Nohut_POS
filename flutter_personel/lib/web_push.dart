/// Web Push for the installed web app. The APK keeps its own local
/// notifications, so everything here is "unsupported" there.
library;

export 'web_push_stub.dart' if (dart.library.js_interop) 'web_push_web.dart';
