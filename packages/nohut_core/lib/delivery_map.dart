/// The little map behind an order we bring ourselves (owner 2026-12-24): shop
/// and customer, a line between them and how far it is. Pure numbers; each app
/// draws them.
library;

import 'dart:math' as math;

typedef GeoPoint = ({double lat, double lng});

/// Our shop, as on Google Maps.
const GeoPoint nohutShop = (lat: 40.7650391, lng: 30.3602224);

/// Where the order goes, or null when the platform sent no usable place.
GeoPoint? customerPlace(Map order) {
  final lat = double.tryParse('${order['customerLat']}'), lng = double.tryParse('${order['customerLng']}');
  // A place more than 100 km away is a wrong value, not a customer.
  if (lat == null || lng == null || !lat.isFinite || !lng.isFinite || lat.abs() > 85 || lng.abs() > 180) return null;
  final p = (lat: lat, lng: lng);
  return metersBetween(nohutShop, p) > 100000 ? null : p;
}

bool maskedContact(String v) => v.contains('*') || RegExp(r'[xX•]{3,}').hasMatch(v);

/// We bring it and know the address or the place: there is a map to show.
bool hasDeliveryMap(Map order) => order['pickup'] != true && (customerPlace(order) != null ||
    '${order['deliveryAddress'] ?? ''}'.trim().isNotEmpty && !maskedContact('${order['deliveryAddress']}'));

/// Straight line over the ground.
double metersBetween(GeoPoint a, GeoPoint b) {
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(b.lat - a.lat), dLng = rad(b.lng - a.lng);
  final h = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(a.lat)) * math.cos(rad(b.lat)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * 6371000 * math.asin(math.min(1, math.sqrt(h)));
}

/// "850 m", "2,4 km".
String distanceText(double meters) => meters < 995 ? '${(meters / 10).round() * 10} m'
    : '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';

typedef MapTile = ({Uri url, double left, double top, double size});

/// What to draw in a window of [width] × [height]: pictures and the two pins.
class DeliveryMapView {
  const DeliveryMapView({required this.zoom, required this.tiles, required this.shop, required this.customer});
  final int zoom;
  final List<MapTile> tiles;
  final ({double x, double y}) shop, customer;
}

({double x, double y}) _world(GeoPoint p, int zoom) {
  final n = 256.0 * (1 << zoom), s = math.sin(p.lat * math.pi / 180);
  return (x: (p.lng + 180) / 360 * n, y: (.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * n);
}

/// The closest zoom where both pins are inside; [sharp] takes pictures of the
/// next zoom at half size, for screens with small dots.
DeliveryMapView deliveryMapView(GeoPoint shop, GeoPoint customer, double width, double height, {bool sharp = false}) {
  // Room for the pins above their point and beside it.
  const side = 34.0, above = 58.0, below = 24.0;
  var zoom = 17;
  while (zoom > 3) {
    final a = _world(shop, zoom), b = _world(customer, zoom);
    if ((a.x - b.x).abs() <= width - 2 * side && (a.y - b.y).abs() <= height - above - below) break;
    zoom--;
  }
  final a = _world(shop, zoom), b = _world(customer, zoom);
  final left = (a.x + b.x) / 2 - width / 2, top = (a.y + b.y) / 2 - (height + above - below) / 2;
  final z = sharp ? zoom + 1 : zoom, size = sharp ? 128.0 : 256.0, last = (1 << z) - 1;
  return DeliveryMapView(zoom: zoom, shop: (x: a.x - left, y: a.y - top), customer: (x: b.x - left, y: b.y - top), tiles: [
    for (var y = math.max(0, (top / size).floor()); y <= math.min(last, ((top + height) / size).floor()); y++)
      for (var x = math.max(0, (left / size).floor()); x <= math.min(last, ((left + width) / size).floor()); x++)
        (url: Uri.https('tile.openstreetmap.org', '/$z/$x/$y.png'), left: x * size - left, top: y * size - top, size: size),
  ]);
}

/// Google Maps with the real way, opened by a tap only. Without a place it
/// looks for the written address.
Uri directionsUrl(Map order) {
  final p = customerPlace(order);
  return Uri.https('www.google.com', '/maps/dir/', {'api': '1', 'origin': '${nohutShop.lat},${nohutShop.lng}',
    'destination': p != null ? '${p.lat},${p.lng}' : '${order['deliveryAddress'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim()});
}
