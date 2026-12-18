import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/operations.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';

// Synthetic bill only.
Json bill() => {
      'id': 7,
      'source': 'Masa',
      'table': 2,
      'batches': [
        {
          'id': 1,
          'lines': [
            {'name': 'Beyrut Tabağı', 'price': 310, 'qty': 2},
            {'name': 'Büyük Ayran', 'price': 40, 'qty': 1},
          ],
        }
      ],
      'payments': <dynamic>[],
      'events': <dynamic>[],
    };

void main() {
  test('İndirim %10 lowers total and due; receipt shows it', () {
    final o = bill();
    expect(orderTotalCents(o), 66000);
    applyOrderDiscount(o, 10, 'Sürekli müşteri', by: 'Ece');
    expect(orderGrossCents(o), 66000);
    expect(orderDiscountCents(o), 6600);
    expect(orderTotalCents(o), 59400);
    expect(orderDueCents(o), 59400);
    final text = billText(o);
    expect(text, contains('Ara toplam 660,00 ₺'));
    expect(text, contains('İndirim %10 -66,00 ₺'));
    expect(text, contains('Toplam 594,00 ₺'));
    recordPayment(o, 59400, 'Kart');
    expect(orderDueCents(o), 0);
  });

  test('needs a reason; refused after a payment or a split; split refused when discounted', () {
    final o = bill();
    expect(() => applyOrderDiscount(o, 10, '', by: 'Ece'), throwsFormatException);
    expect(() => applyOrderDiscount(o, 101, 'x y', by: 'Ece'), throwsFormatException);
    applyOrderDiscount(o, 20, 'İkram', by: 'Ece');
    expect(() => addGuest(o, 'Ali'), throwsFormatException);
    expect(() => splitEqually(o, 2), throwsFormatException);
    applyOrderDiscount(o, 0, '', by: 'Ece');
    expect(o.containsKey('discount'), isFalse);
    expect(orderTotalCents(o), 66000);
    recordPayment(o, 10000, 'Nakit', receivedCents: 10000);
    expect(() => applyOrderDiscount(o, 10, 'Geç kaldı', by: 'Ece'), throwsFormatException);
  });

  test('platform orders and %100', () {
    final o = bill()..['source'] = 'Trendyol Go';
    expect(() => applyOrderDiscount(o, 10, 'x y', by: 'Ece'), throwsFormatException);
    final free = bill();
    applyOrderDiscount(free, 100, 'İkram', by: 'Ece');
    expect(orderTotalCents(free), 0);
    expect(orderDueCents(free), 0);
  });
}
