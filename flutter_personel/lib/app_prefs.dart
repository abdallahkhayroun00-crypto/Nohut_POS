/// Look of the app on this phone: light, dark or the phone's own setting
/// (owner 2026-12-22), and Turkish system texts (date and time pickers).
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'tr.dart';
import 'app_lang.dart';
import 'app_locale.dart';
import 'style.dart';

final appTheme = ValueNotifier<ThemeMode>(ThemeMode.system);
const _storage = FlutterSecureStorage();
const _key = 'app_theme';

Future<void> loadAppTheme() async {
  try {
    final v = await _storage.read(key: _key);
    appTheme.value = ThemeMode.values.where((m) => m.name == v).firstOrNull ?? ThemeMode.system;
  } catch (_) {/* the phone's own setting */}
}

Future<void> setAppTheme(ThemeMode mode) async {
  appTheme.value = mode;
  try {
    await _storage.write(key: _key, value: mode.name);
  } catch (_) {}
}

class NohutMaterialApp extends StatelessWidget {
  const NohutMaterialApp({super.key, required this.title, required this.home, this.languageServer});
  /// Asks for the language once (the signed-in apps).
  /// Set once a person is signed in: the choice is saved for them.
  final LangServer? languageServer;
  final String title;
  final Widget home;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([appTheme, appLang]),
    builder: (context, _) => MaterialApp(
      title: title,
      debugShowCheckedModeBanner: false,
      theme: NohutStyle.theme,
      darkTheme: NohutStyle.darkTheme,
      themeMode: appTheme.value,
      locale: localeOf(appLang.value),
      supportedLocales: appLocales,
      localizationsDelegates: appLocalizations,
      home: switch (languageServer) { final s? => LanguageOffer(server: s, child: home), _ => home },
    ),
  );
}

/// Açık / Koyu / Sistem, in Ayarlar.
class ThemePicker extends StatelessWidget {
  const ThemePicker({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: appTheme,
    builder: (context, mode, _) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: SegmentedButton<ThemeMode>(
        key: const ValueKey('theme-picker'),
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text('Açık¦tema')),
          ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text('Koyu')),
          ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.phone_android), label: Text('Sistem')),
        ],
        selected: {mode},
        onSelectionChanged: (v) => setAppTheme(v.first),
      ),
    ),
  );
}
