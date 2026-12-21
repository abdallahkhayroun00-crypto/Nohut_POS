import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/event_popup.dart';

void main() {
  test('website booking card shows who, when, table and pre-order', () {
    final e = reservationEvent({
      'id': 'Wx', 'ref': 'AB12CD34', 'name': 'Selma Yılmaz', 'party': 4, 'status': 'awaitingConfirmation',
      'start': '2027-03-02T16:30:00Z', 'tables': [3],
      'preorder': {'lines': [{'name': 'Beyrut Tabağı', 'qty': 2}]}, 'note': 'Doğum günü',
    });
    expect(e.kicker, 'WEB SİTESİNDEN REZERVASYON TALEBİ');
    expect(e.title, 'Selma Yılmaz · 4 kişi');
    expect(e.subtitle, '02.03 · 19:30 · Masa 3 · Ref AB12CD34');
    expect(e.lines, ['2 × Beyrut Tabağı']);
    expect(e.urgent, isTrue);
    expect(e.note, contains('Doğum günü'));
  });

  test('online order and review cards', () {
    final o = onlineOrderEvent({'orderNumber': '1042', 'customerName': 'Ali', 'pickup': false, 'totalCents': 45000,
      'lines': [{'name': 'Falafel Dürüm', 'qty': 2, 'options': ['Acılı']}]});
    expect(o.title, 'Sipariş #1042');
    expect(o.lines.single, '2 × Falafel Dürüm · Acılı');
    final r = reviewEvent([{'eventId': 'review:1', 'severity': 'high', 'body': '1.0 ★ Soğuk geldi'}]);
    expect(r.urgent, isTrue);
    expect(r.payload['ids'], ['review:1']);
  });

  testWidgets('the card has Tamam and open buttons', (tester) async {
    var opened = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PosEventPopup(
      event: reservationEvent({'name': 'Selma', 'party': 2, 'start': '2027-03-02T16:30:00Z', 'tables': []}),
      onOpen: () => opened = true, onDismiss: () {}))));
    expect(find.text('Masa seçilmedi', findRichText: true), findsNothing);
    expect(find.textContaining('Masa seçilmedi'), findsOneWidget);
    await tester.tap(find.byKey(const Key('event-popup-open')));
    expect(opened, isTrue);
  });
}
