// Windows Personel › Maaşlar with data: rate change inside the week,
// partial payment (Kısmen Ödendi). Synthetic names and numbers only. PNGs
// only when NOHUT_RENDER_DIR is set.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/finance_sync_server.dart';
import 'package:nohut_falafel_desktop/main.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/workforce.dart';

import 'pos_flow_render_test.dart' show click, shot;

void main() {
  testWidgets('weekly payroll with a rate change and a partial payment', (t) async {
    await t.runAsync(() async {
      final body = FontLoader(NohutBrand.bodyFont)
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
      final heading = FontLoader(NohutBrand.headingFont)
        ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await Future.wait([body.load(), heading.load(), icons.load()]);
    });
    final dir = Directory.systemTemp.createTempSync('nohut-payroll-render');
    final file = '${dir.path}/db.sqlite3';
    final store = PosStore(databaseFile: file);
    final people = asMaps(store.read().data['employees']);
    final a = people[0]['id'] as int, b = people[1]['id'] as int;
    final s0 = store.read();
    for (final e in (s0.data['employees'] as List).cast<Map>().skip(2)) {
      e['active'] = false;
    }
    store.replace(s0.data, s0.revision);
    // The week Mon 23 – Sun 29 Nov 2026; "today" is Sat 28 Nov.
    final now = DateTime.utc(2026, 11, 28, 12);
    Json mgr(String id, String action, Map<String, dynamic> data) => FinanceSyncServer.managerWrite(store,
        {'requestId': 'req-render-payroll-$id', 'operation': 'managerWrite', 'action': action, 'data': data, 'actor': 'mudur'});
    void work(int who, String id, String date, String start, String end) =>
        applyWorkCommand(store, {'requestId': id, 'action': 'work_save', 'date': date, 'start': start,
          'end': end, 'breakMinutes': 0}, actorId: who, actorName: 'x', now: now);
    mgr('r1', 'payroll_rate', {'employeeId': a, 'payType': 'Saatlik', 'rateCents': 10000, 'effectiveFrom': '2026-11-01'});
    mgr('r2', 'payroll_rate', {'employeeId': a, 'payType': 'Saatlik', 'rateCents': 12000, 'effectiveFrom': '2026-11-25'});
    work(a, 'rw-0001', '2026-11-24', '09:00', '17:00');
    work(a, 'rw-0002', '2026-11-25', '09:00', '17:00');
    mgr('p1', 'payroll_payment', {'employeeId': a, 'weekStart': '2026-11-23', 'paidOn': '2026-11-27',
      'method': 'Nakit', 'cashCents': 80000});
    work(b, 'rw-0003', '2026-11-26', '12:00', '18:00'); // no rate set for this person
    store.dispose();

    t.view.physicalSize = const Size(1536, 864);
    t.view.devicePixelRatio = 1;
    addTearDown(() async {
      await t.pumpWidget(const SizedBox.shrink());
      t.view.reset();
      dir.deleteSync(recursive: true);
    });
    await t.pumpWidget(NohutFalafelApp(databaseFile: file, startServer: false));
    await t.pumpAndSettle();
    await click(t, find.byKey(const ValueKey('navigation-staff')));
    await click(t, find.byKey(const ValueKey('staff-tab-Maaşlar')));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 250));
    }
    expect(t.takeException(), isNull);
    await shot(t, 'payroll-1-week');
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
