import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/notification_events.dart';
import 'package:nohut_falafel_desktop/order_alert_text.dart';

void main() {
  final order = {
    'id': 5, 'source': 'Masa', 'table': 3,
    'batches': [
      {'id': 1, 'createdAt': '2026-12-22T09:00:00.000Z', 'lines': [
        {'name': 'Falafel Dürüm', 'qty': 2, 'price': 140, 'note': 'Acılı', 'removed': ['Soğan']},
        {'name': 'İptal edilen', 'qty': 1, 'price': 10, 'voided': true},
        {'name': '2’li Menü', 'qty': 1, 'price': 300, 'components': [{'name': 'Ayran', 'removed': [], 'note': ''}]}]},
      {'id': 2, 'createdAt': '2026-12-22T09:20:00.000Z', 'lines': [{'name': 'Humus', 'qty': 1, 'price': 165}]},
    ],
  };
  Map<String, dynamic> state(String action, String at) => {
    'orders': [order], 'staffNotices': [{'id': 'n', 'orderId': 5, 'staff': 'Test Personel', 'action': action, 'table': 3, 'at': at}]};

  test('A staff order alert names every product, quantity, note and the total', () {
    final e = deriveOperationalEvents(state('Yeni sipariş', '2026-12-22T09:00:01.000Z')).single;
    expect(e['title'], 'Yeni sipariş · Masa 3');
    expect(e['body'], '2× Falafel Dürüm\n– Çıkar: Soğan\nNot: Acılı\n1× 2’li Menü\n– Ayran\nToplam 580,00 ₺ · Test Personel');
  });

  test('An extra order names only what was added', () {
    final e = deriveOperationalEvents(state('Ek sipariş', '2026-12-22T09:20:01.000Z')).single;
    expect(e['body'], '1× Humus\nToplam 165,00 ₺ · Test Personel');
  });

  test('A Trendyol order has the same text as the cloud', () {
    final e = deriveOperationalEvents({'trendyolGoOrders': [{'packageId': 'p', 'orderNumber': '9', 'createdAt': '2026-12-22T09:00:00Z',
      'totalCents': 125000, 'pickup': true, 'customerNote': ' Acele\n lütfen ', 'lines': [
        {'name': 'Falafel Dürüm', 'qty': 2, 'options': ['Büyük'], 'extras': ['Humus'], 'removed': ['Soğan']}, {'name': 'Ayran', 'qty': 1}]}]}).single;
    expect(e['body'], '2× Falafel Dürüm\n– Büyük\n– Ekstra: Humus\n– Çıkar: Soğan\n1× Ayran\nMüşteri notu: Acele lütfen\nToplam 1.250,00 ₺ · Gel-Al');
  });

  test('A huge order still fits and keeps the total', () {
    final t = orderAlertText([for (var i = 0; i < 40; i++) {'name': 'Ü' * 90, 'qty': 1, 'note': 'n' * 300}], totalCents: 100, who: 'Test');
    expect(t.length, lessThanOrEqualTo(950));
    expect(t.split('\n').last, 'Toplam 1,00 ₺ · Test');
  });
}
