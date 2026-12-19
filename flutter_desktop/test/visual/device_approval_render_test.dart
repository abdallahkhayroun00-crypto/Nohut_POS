// "Yeni cihaz girişi" on the Nohut POS (owner 2026-12-18): a new phone user
// is approved with a role and, optionally, an employee — in one tap.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/cloud_device_approval.dart';

final boundary = GlobalKey();

void main() {
  testWidgets('approval dialog: role, employee preselected by name, Onayla returns the choice', (t) async {
    final dir = Platform.environment['NOHUT_RENDER_DIR'];
    t.view.physicalSize = const Size(1100, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(() { t.view.resetPhysicalSize(); t.view.resetDevicePixelRatio(); });
    if (dir != null) {
      await t.runAsync(() async {
        await Future.wait([
          (FontLoader(NohutBrand.bodyFont)
                ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
                ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'))
                ..addFont(rootBundle.load('assets/brand/fonts/Barlow-SemiBold.ttf')))
              .load(),
          (FontLoader(NohutBrand.headingFont)..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'))).load(),
          (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load(),
        ]);
      });
    }
    final request = DeviceLinkRequest.fromJson({
      'requestId': 'r1', 'username': 'selma', 'role': 'Personel', 'label': 'Android',
      'requestedAt': '2026-12-18T20:10:00Z',
    })!;
    DeviceLinkDecision? got;
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: NohutBrand.theme(),
      builder: (_, child) => RepaintBoundary(key: boundary, child: child),
      home: Builder(builder: (context) => Scaffold(
          backgroundColor: const Color(0xff7d8a80),
          body: Center(child: FilledButton(
            onPressed: () async => got = await showDialog<DeviceLinkDecision>(context: context,
                builder: (_) => DeviceApprovalDialog(request: request, employees: const {3: 'Selma Kaya', 4: 'Mehmet Demir'})),
            child: const Text('aç'),
          )),
        )),
    ));
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    expect(find.text('Yeni cihaz girişi'), findsOneWidget);
    expect(find.text('selma'), findsOneWidget);
    expect(find.text('Selma Kaya'), findsOneWidget, reason: 'employee preselected from the username');
    if (dir != null) {
      await t.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$dir/pos-yeni-cihaz-onayla.png').writeAsBytes(bytes!.buffer.asUint8List());
      });
    }
    await t.tap(find.byKey(const ValueKey('device-approval-approve')));
    await t.pumpAndSettle();
    expect(got?.approve, true);
    expect(got?.role, 'Personel');
    expect(got?.employeeId, 3);
  });
}
