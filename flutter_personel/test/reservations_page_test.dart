// Rezervasyonlar on the APK: Misafir Geldi and Yeni Rezervasyon send the
// Windows commands with request id, revision and the acting staff member.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/reservations_page.dart';
import 'package:nohut_personel/style.dart';

import 'visual/render_harness.dart';

class _Api extends NohutApi {
  final actions = <Map<String, dynamic>>[];
  Map<String, dynamic> state = {};
  @override
  Future<Map<String, dynamic>> submitAction(Map<String, dynamic> payload) async {
    actions.add(payload);
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> bootstrap() async => {'revision': 8, 'state': state, 'serverId': 's'};
}

void main() {
  setUpAll(loadNohutFonts);
  testWidgets('list, Misafir Geldi, WhatsApp buttons and a new booking with phone suggestion', (t) async {
    final api = _Api();
    final c = PersonelController(api, StaffNotifications())
      ..online = true
      ..revision = 7;
    // Stay inside today's Istanbul day (UTC+3) even when the suite runs late at night.
    final nowUtc = DateTime.now().toUtc();
    final local = nowUtc.add(const Duration(hours: 3));
    final dayEndUtc = DateTime.utc(local.year, local.month, local.day, 23, 59).subtract(const Duration(hours: 3));
    final soonAt = nowUtc.add(const Duration(minutes: 40));
    final soon = (soonAt.isBefore(dayEndUtc) ? soonAt : dayEndUtc).toIso8601String();
    final later = DateTime.now().toUtc().add(const Duration(days: 1)).toIso8601String();
    c.state = api.state = {
      'reservations': [
        {'id': 'r1', 'ref': 'NF-7K2Q', 'status': 'confirmed', 'start': soon, 'party': 4, 'tables': [3], 'name': 'Örnek Misafir A.',
          'phone': '+905320000001', 'source': 'Website', 'whatsappUrl': 'https://wa.me/905320000001?text=x',
          'preorder': [{'name': 'Falafel Dürüm', 'qty': 2, 'cents': 16000}]},
        {'id': 'r2', 'ref': 'NF-3MA1', 'status': 'awaitingConfirmation', 'start': later, 'party': 2, 'tables': [2],
          'name': 'Örnek Misafir B.', 'phone': '+905320000002', 'source': 'WhatsApp', 'whatsappUrl': 'https://wa.me/905320000002?text=x',
          'preorder': []},
      ],
      'customers': [{'id': 41, 'name': 'Örnek Müşteri G.', 'phone': '0537 000 00 41'}],
    };
    await renderScreen(t, 'apk-rezervasyon-1-liste',
        MaterialApp(debugShowCheckedModeBanner: false, theme: NohutStyle.theme, home: ReservationsPage(c: c, staffId: () => 2)));
    expect(find.text('Bugün'), findsOneWidget);
    expect(find.text('Örnek Misafir B. · 2 kişi'), findsOneWidget, reason: 'tomorrow, still active');
    await t.tap(find.text('Örnek Misafir A. · 4 kişi'));
    await t.pumpAndSettle();
    expect(find.text("WhatsApp'tan Onay İste"), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('reservation-checkin')));
    await t.pumpAndSettle();
    expect(api.actions.single, containsPair('action', 'reservation.checkIn'));
    expect(api.actions.single, containsPair('reservationId', 'r1'));
    expect(api.actions.single, containsPair('staffId', 2));
    expect(api.actions.single, containsPair('expectedRevision', 7));
    expect(api.actions.single['requestId'], isA<String>());

    await t.tap(find.byKey(const ValueKey('new-reservation')));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Telefon *'), '0537');
    await t.pumpAndSettle();
    expect(find.text('Örnek Müşteri G.'), findsOneWidget);
    await t.tap(find.text('Örnek Müşteri G.'));
    await t.enterText(find.widgetWithText(TextField, 'Saat (SS:DD) *'), '20:30');
    await t.tap(find.text('Masa 5'));
    await t.pumpAndSettle();
    await t.tap(find.text('Kaydet'));
    await t.pumpAndSettle();
    final create = api.actions.last;
    expect(create['action'], 'reservation.create');
    expect(create['phone'], '0537 000 00 41');
    expect(create['name'], 'Örnek Müşteri G.');
    expect(create['tables'], [5]);
    expect(t.takeException(), isNull);
  });
}
