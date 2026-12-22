import 'dart:async';


import 'app_lang.dart';
import 'tr.dart';
import 'app_prefs.dart';
import 'cloud_link.dart' show CloudLink;
import 'home.dart';
import 'pair_page.dart';
import 'browser_storage.dart';
import 'pos_api.dart';
import 'web_sign_in.dart' show WebLogin;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  useBrowserStorageIfNeeded();
  unawaited(loadAppTheme());
  unawaited(loadAppLang());
  runApp(const NohutPersonelApp());
}

/// Separate Android Flutter engine, not an embedded web page.
class NohutPersonelApp extends StatefulWidget {
  const NohutPersonelApp({super.key, this.signIn, this.cloud, this.onSignOut});

  /// Cloud-only Nohut app (app_main.dart): already signed in; no kasa pairing.
  final CloudLink? cloud;
  final VoidCallback? onSignOut;

  /// Restaurant browser build: the shared three-step sign-in replaces the
  /// pairing page (see web_main.dart).
  final Widget Function(WebLogin login)? signIn;

  @override
  State<NohutPersonelApp> createState() => _NohutPersonelAppState();
}

class _NohutPersonelAppState extends State<NohutPersonelApp>
    with WidgetsBindingObserver {
  late final controller =
      PersonelController(NohutApi(), StaffNotifications());
  bool initialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await controller.api.enableCloud('personel', link: widget.cloud);
      await controller.start();
    } catch (e) {
      debugPrint('Android initialization failed: $e');
    }
    if (mounted) setState(() => initialized = true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && controller.api.paired) {
      unawaited(controller.refresh());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NohutMaterialApp(languageServer: widget.cloud?.appLanguage,
    title: 'Nohut Personel',
    home: !initialized
        ? const Scaffold(body: Center(child: CircularProgressIndicator()))
        : controller.api.paired
            ? StaffHome(
                controller: controller,
                onUnpair: () {
                  if (widget.onSignOut != null) {
                    widget.onSignOut!();
                    return;
                  }
                  setState(() {});
                },
              )
            : widget.onSignOut != null
                ? _SignedOut(onSignOut: widget.onSignOut!)
            : widget.signIn != null
                ? widget.signIn!((user, pin) async {
                    controller.api.useServer(NohutApi.webOrigin!);
                    await controller.api.login(user, pin);
                    await controller.refresh();
                    if (mounted) setState(() {});
                  })
                : PairPage(
                    controller: controller,
                    onPaired: () => setState(() {}),
                  ),
  );
}

/// Cloud app: the session ended (PIN locked, revoked); back to sign-in.
class _SignedOut extends StatelessWidget {
  const _SignedOut({required this.onSignOut});
  final VoidCallback onSignOut;
  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => onSignOut());
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
