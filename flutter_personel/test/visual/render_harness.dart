// Renders real widgets to PNG with the bundled fonts, for visual review.
// Writes files only when NOHUT_RENDER_DIR is set; otherwise it is a smoke
// test that the screens build and lay out without overflow.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/app_locale.dart';
import 'package:nohut_personel/tr.dart' show AppLang, appLang, redrawAll;

Future<void> loadNohutFonts() async {
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      loader.addFont(File(f).readAsBytes().then((b) => ByteData.view(b.buffer)));
    }
    await loader.load();
  }
  await family('Barlow', ['assets/Barlow-Regular.ttf', 'assets/Barlow-SemiBold.ttf', 'assets/Barlow-Bold.ttf']);
  await family('Bree', ['assets/BreeSerif-Regular.ttf']);
  await family('Marhey', ['assets/Marhey-600.ttf']);
  await family('Tajawal', ['assets/Tajawal-500.ttf', 'assets/Tajawal-700.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter';
  final icons = '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) await family('MaterialIcons', [icons]);
}

/// A [MaterialApp] of a test that follows the language of the app.
class LangApp extends MaterialApp {
  const LangApp({super.key, super.debugShowCheckedModeBanner = false, super.theme, super.darkTheme, super.themeMode, super.home, super.navigatorKey, super.builder});
  @override
  Locale get locale => localeOf(appLang.value);
  @override
  Iterable<Locale> get supportedLocales => appLocales;
  @override
  Iterable<LocalizationsDelegate<dynamic>> get localizationsDelegates => appLocalizations;
}

/// Draws the screen as it is now in all four languages: a text that is too
/// long or a layout that breaks from right to left fails the test. [save]
/// gets '' for Turkish and '-en', '-fr', '-ar' for the others.
Future<void> inEveryLanguage(WidgetTester t, Future<void> Function(String suffix) save) async {
  if (appLang.value != AppLang.tr) return save('-${appLang.value.name}');
  try {
    for (final l in AppLang.values) {
      appLang.value = l;
      redrawAll();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull, reason: 'language ${l.name}');
      await save(l == AppLang.tr ? '' : '-${l.name}');
    }
  } finally {
    appLang.value = AppLang.tr;
    redrawAll();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }
}

/// Pumps [child] at a phone size and, if requested, saves a PNG.
Future<void> renderScreen(WidgetTester t, String name, Widget child,
    {Size size = const Size(412, 915), double ratio = 2, Brightness brightness = Brightness.light,
    Future<void> Function(WidgetTester t)? before}) async {
  // Real shadows while rendering; restored before the test ends, because
  // newer SDKs check painting debug flags before tear-downs run.
  final shadows = debugDisableShadows;
  debugDisableShadows = false;
  try {
    await _render(t, name, child, size: size, ratio: ratio, brightness: brightness, before: before);
  } finally {
    debugDisableShadows = shadows;
  }
}

Future<void> _render(WidgetTester t, String name, Widget child,
    {required Size size, required double ratio, required Brightness brightness,
    Future<void> Function(WidgetTester t)? before}) async {
  t.view.physicalSize = size * ratio;
  t.view.devicePixelRatio = ratio;
  t.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
  final key = GlobalKey();
  await t.pumpWidget(RepaintBoundary(key: key, child: child));
  await t.pumpAndSettle();
  if (before != null) await before(t);
  await inEveryLanguage(t, (suffix) => _save(t, key, '$name$suffix', ratio));
}

Future<void> _save(WidgetTester t, GlobalKey key, String name, double ratio) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    // Let images (logo) decode.
    for (final e in find.byType(Image).evaluate()) {
      final img = e.widget as Image;
      await precacheImage(img.image, e);
    }
  });
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: ratio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

final shotKey = GlobalKey();

/// Saves the screen under [shotKey] as it is now (only with NOHUT_RENDER_DIR).
Future<void> shot(WidgetTester t, String name) => inEveryLanguage(t, (suffix) => _shot(t, '$name$suffix'));

Future<void> _shot(WidgetTester t, String name) async {
  final dir = Platform.environment['NOHUT_RENDER_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e, onError: (_, _) {});
    }
  });
  await t.pump(const Duration(milliseconds: 300));
  await t.runAsync(() async {
    final image = await (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}
