import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/nohut_ui.dart';
import 'package:nohut_falafel_desktop/notice.dart';
import 'package:nohut_falafel_desktop/windows_toast_settings.dart';
import 'package:nohut_falafel_desktop/windows_toasts.dart';

Future<void> show(WidgetTester t, Widget child, {double width = 1000}) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Scaffold(body: SingleChildScrollView(child: child))));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('page head: the main button is the last one, at the right edge', (t) async {
    final bar = NohutBar(title: 'Başlık',
      actions: [OutlinedButton(onPressed: () {}, child: const Text('İkinci'))],
      primary: FilledButton(onPressed: () {}, child: const Text('Ana')));
    await show(t, bar);
    final main = t.getRect(find.widgetWithText(FilledButton, 'Ana'));
    expect(main.left, greaterThan(t.getRect(find.widgetWithText(OutlinedButton, 'İkinci')).right));
    expect(main.right, closeTo(1000, 1));
    await show(t, bar, width: 360);
    expect(t.takeException(), isNull);
  });

  testWidgets('askNotice: cancel and closing answer no, the button yes', (t) async {
    bool? answer;
    await show(t, Builder(builder: (c) => TextButton(child: const Text('Sor'),
      onPressed: () async => answer = await askNotice(c, 'Silinsin mi?', 'Ayrıntı',
        confirm: 'Sil', tone: NoticeTone.danger))));
    for (final (tap, want) in [('Vazgeç', false), ('Sil', true)]) {
      await t.tap(find.text('Sor'));
      await t.pumpAndSettle();
      expect(find.text('Ayrıntı'), findsOneWidget);
      await t.tap(find.text(tap));
      await t.pumpAndSettle();
      expect(answer, want);
    }
  });

  testWidgets('Windows notifications setting says when Windows blocks them', (t) async {
    const channel = MethodChannel('test/toasts');
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c.method);
      return c.method == 'status' ? 'app' : null;
    });
    bool? on;
    await show(t, WindowsToastSettings(toasts: WindowsToasts(channel: channel, supported: true),
      on: true, change: (v) => on = v));
    expect(find.textContaining('bildirimleri kapalı'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('windows-toasts-test')));
    await t.pumpAndSettle();
    expect(calls, contains('show'));
    await t.tap(find.byKey(const ValueKey('windows-toasts')));
    expect(on, isFalse);
  });
}
