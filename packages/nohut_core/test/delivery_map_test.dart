import 'package:nohut_core/delivery_map.dart';
import 'package:test/test.dart';

void main() {
  // Synthetic places near the shop.
  Map at(Object? lat, Object? lng, [String address = '']) => {'customerLat': lat, 'customerLng': lng, 'deliveryAddress': address};

  test('a place is used only when it can be a customer', () {
    expect(customerPlace(at(40.78, 30.37)), (lat: 40.78, lng: 30.37));
    expect(customerPlace(at('40.78', '30.37')), isNotNull);
    for (final bad in [at(null, null), at(0, 0), at('x', 30), at(48.85, 2.35), at(double.nan, 30)]) { expect(customerPlace(bad), isNull); }
    expect(hasDeliveryMap(at(null, null, 'Örnek Cadde 3')), isTrue);
    expect(hasDeliveryMap(at(null, null, 'Örn*** Cadde')), isFalse);
    expect(hasDeliveryMap(at(null, null)), isFalse);
    expect(hasDeliveryMap({...at(40.78, 30.37), 'pickup': true}), isFalse);
  });

  test('distance as people say it', () {
    // One minute of latitude is one sea mile.
    expect(metersBetween((lat: 40, lng: 30), (lat: 40 + 1 / 60, lng: 30)), closeTo(1853, 5));
    expect([distanceText(4), distanceText(846), distanceText(996), distanceText(2440)], ['0 m', '850 m', '1,0 km', '2,4 km']);
  });

  test('both pins are inside and the pictures cover the whole window', () {
    for (final to in [(lat: 40.7651, lng: 30.3603), (lat: 40.78, lng: 30.37), (lat: 40.70, lng: 30.50), (lat: 41.2, lng: 29.9)]) {
      for (final (w, h) in [(320.0, 260.0), (560.0, 330.0)]) {
        for (final sharp in [false, true]) {
          final v = deliveryMapView(nohutShop, to, w, h, sharp: sharp);
          for (final p in [v.shop, v.customer]) {
            expect(p.x, inInclusiveRange(30, w - 30));
            expect(p.y, inInclusiveRange(50, h - 20));
          }
          expect(v.tiles.map((t) => t.left).reduce((a, b) => a < b ? a : b), lessThanOrEqualTo(0));
          expect(v.tiles.map((t) => t.top + t.size).reduce((a, b) => a > b ? a : b), greaterThanOrEqualTo(h));
          expect(v.tiles.length, lessThanOrEqualTo(30));
        }
      }
    }
    expect(deliveryMapView(nohutShop, (lat: 40.7651, lng: 30.3603), 320, 260).tiles.first.url.toString(),
        matches(r'^https://tile\.openstreetmap\.org/17/\d+/\d+\.png$'));
  });

  test('the way opens by place, else by the written address', () {
    expect(directionsUrl(at(40.78, 30.37)).queryParameters['destination'], '40.78,30.37');
    expect(directionsUrl(at(null, null, 'Örnek Cadde\n 3')).queryParameters['destination'], 'Örnek Cadde 3');
  });
}
