import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/photo_crop.dart';
import 'package:nohut_personel/photo_crop_page.dart';
import 'package:nohut_personel/style.dart';

import 'visual/render_harness.dart';

void main() {
  setUpAll(loadNohutFonts);
  testWidgets('Anyone can centre their face; the link keeps the picture', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    String? link;
    Future<void> open(String start) async {
      await t.pumpWidget(RepaintBoundary(key: shotKey, child: MaterialApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme,
        home: Scaffold(body: Builder(builder: (c) => TextButton(child: const Text('aç'),
          onPressed: () async => link = await cropPhoto(c, start, 'Test Personel')))))));
      await t.tap(find.text('aç'));
      await t.pumpAndSettle();
    }
    await open('https://example.test/a.jpg?s=1');
    await t.drag(find.byKey(const ValueKey('crop-zoom')), const Offset(20, 0));
    await t.pumpAndSettle();
    await t.drag(find.byKey(const ValueKey('crop-preview')), const Offset(-60, 40));
    await t.pumpAndSettle();
    await shot(t, 'yuz-ortala');
    await t.tap(find.byKey(const ValueKey('crop-done')));
    await t.pumpAndSettle();
    final crop = photoCrop(link!);
    expect(crop.url, 'https://example.test/a.jpg?s=1');
    expect(crop.zoom, greaterThan(1));
    expect(crop.x, greaterThan(.5));
    expect(crop.y, lessThan(.5));
    await open(link!);
    await t.tap(find.byKey(const ValueKey('crop-reset')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('crop-done')));
    await t.pumpAndSettle();
    expect(link, 'https://example.test/a.jpg?s=1');
  });
}
