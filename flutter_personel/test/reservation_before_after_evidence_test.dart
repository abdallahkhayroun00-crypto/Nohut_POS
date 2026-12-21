// Same synthetic malformed record on the pinned pre-fix and post-fix code.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/reservations_page.dart';
import 'package:nohut_personel/style.dart';
import 'visual/render_harness.dart';

void main() {
  setUpAll(loadNohutFonts);
  testWidgets('same malformed reservation fixture before and after', (t) async {
    final baseline = Platform.environment['NOHUT_AUDIT_BASELINE'] == '1';
    final c = PersonelController(NohutApi(), StaffNotifications())..online = true;
    addTearDown(c.dispose);
    c.state = {'reservations': [
      {'id': 'malformed', 'start': 'invalid'},
      {'id': 'valid', 'start': DateTime.now().toUtc().add(const Duration(days: 1)).toIso8601String(),
        'status': 'confirmed', 'party': 2, 'tables': [1], 'name': 'Örnek Misafir', 'ref': 'NF-TEST'},
    ]};
    await renderScreen(t, baseline ? 'before-malformed-reservation' : 'after-malformed-reservation',
      MaterialApp(theme: NohutStyle.theme, home: ReservationsPage(c: c, staffId: () => 1)),
      size: const Size(390, 844), ratio: 2);
    final exception = t.takeException();
    if (baseline) {
      expect(exception, isNotNull, reason: 'the pre-fix build must reproduce the crash');
    } else {
      expect(exception, isNull);
      expect(find.text('Örnek Misafir · 2 kişi'), findsOneWidget);
      expect(find.textContaining('rezervasyonun tarihi geçersiz'), findsOneWidget);
    }
  });
}
