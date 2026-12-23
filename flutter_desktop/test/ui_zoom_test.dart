import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/ui_zoom.dart';

void main() {
  tearDown(() => uiZoom.value = 100);

  test('a missing or unknown value is 100', () {
    expect(uiZoomOf({'uiZoom': 80}), 80);
    expect(uiZoomOf({'uiZoom': 5}), 100);
    expect(uiZoomOf(null), 100);
  });

  testWidgets('zoom out gives pages and dialogs more room; the page keeps its state', (t) async {
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final saved = <int>[];
    late Size page, dialog;
    await t.pumpWidget(MaterialApp(theme: NohutBrand.theme(), builder: (c, child) => UiZoom(child: child!),
      home: Scaffold(body: Builder(builder: (c) {
        page = MediaQuery.sizeOf(c);
        return Column(children: [UiZoomSetting(save: saved.add), const TextField(),
          TextButton(child: const Text('Pencere'), onPressed: () => showDialog<void>(context: c, builder: (d) {
            dialog = MediaQuery.sizeOf(d);
            return const AlertDialog(content: Text('İçerik'));
          }))]);
      }))));
    await t.enterText(find.byType(TextField), 'yarım');
    await t.tap(find.byKey(const ValueKey('ui-zoom-out')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ui-zoom-out')));
    await t.pumpAndSettle();
    expect(saved, [90, 80]);
    expect(page, const Size(1500, 1000));
    expect(find.text('yarım'), findsOneWidget);
    expect(t.getRect(find.byType(Scaffold)), const Rect.fromLTWH(0, 0, 1200, 800));
    await t.tap(find.text('Pencere'));
    await t.pumpAndSettle();
    expect(dialog, const Size(1500, 1000));
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ui-zoom-reset')));
    await t.pumpAndSettle();
    expect(page, const Size(1200, 800));
  });
}
