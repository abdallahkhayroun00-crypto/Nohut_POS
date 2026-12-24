/// "Harita" of an order we bring ourselves (owner 2026-12-24, the first of two
/// designs): green head with the distance, the map, the address and the way.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nohut_core/delivery_map.dart';

import 'brand.dart';
import 'pos_logic.dart' show Json;
import 'trendyol_go_ui.dart' show openExternalPage;

Future<void> showDeliveryMap(BuildContext context, Json order) => showDialog<void>(context: context, builder: (_) => DeliveryMapWindow(order: order));

/// The button, only for an order with a way to show.
Widget? deliveryMapButton(BuildContext context, Json order) => order['deliveryType'] == 'STORE' && hasDeliveryMap(order)
    ? OutlinedButton.icon(key: ValueKey('map-${order['packageId'] ?? order['orderNumber']}'), onPressed: () => showDeliveryMap(context, order),
        icon: const Icon(Icons.map_outlined, size: 19), label: const Text('Harita'), style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), backgroundColor: Colors.white))
    : null;

class DeliveryMapWindow extends StatelessWidget {
  const DeliveryMapWindow({super.key, required this.order, this.open});
  final Json order;
  final Future<void> Function(Uri url)? open;

  @override
  Widget build(BuildContext context) {
    const gold = Color(0xffe2c47e), soft = Color(0xffa9c6b8);
    final place = customerPlace(order);
    String field(String key) => '${order[key] ?? ''}'.trim();
    final phone = field('customerPhone'), address = field('deliveryAddress'), name = field('customerName'), note = field('customerNote');
    final height = MediaQuery.sizeOf(context).height;
    return Dialog(key: const ValueKey('delivery-map'), backgroundColor: Colors.white, clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: 720, maxHeight: height * .92), child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(color: NohutBrand.green, padding: const EdgeInsets.fromLTRB(20, 14, 8, 14), child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('#${order['dailyNumber'] ?? order['orderNumber'] ?? ''}', style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 25, height: 1.2, color: Colors.white)),
              const Text('Trendyol Go · Restoran Kuryesi', style: TextStyle(fontSize: 14, color: soft)),
            ])),
            if (place != null) Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(distanceText(metersBetween(nohutShop, place)), key: const ValueKey('map-distance'),
                style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 25, height: 1.2, color: gold)),
              const Text('kuş uçuşu', style: TextStyle(fontSize: 14, color: soft)),
            ]),
            const SizedBox(width: 6),
            IconButton(key: const ValueKey('map-x'), tooltip: 'Kapat', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: soft)),
          ])),
          if (place != null) SizedBox(height: (height * .5).clamp(240, 420), child: DeliveryMap(customer: place)),
          Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 18), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (place == null) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('Trendyol bu siparişin konumunu göndermedi. Yol Tarifi yazılı adresi arar.',
              key: ValueKey('map-no-place'), style: TextStyle(fontSize: 14.5, color: NohutBrand.muted))),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(child: Container(padding: const EdgeInsets.only(left: 12), decoration: const BoxDecoration(border: Border(left: BorderSide(color: NohutBrand.gold, width: 4))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (name.isNotEmpty) Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: NohutBrand.green)),
                  if (phone.isNotEmpty) SelectableText('Tel: $phone', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
                  if (address.isNotEmpty) SelectableText(address, key: const ValueKey('map-address'), style: const TextStyle(fontSize: 15.5, height: 1.35)),
                  if (note.isNotEmpty) Text('Not: $note', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: NohutBrand.warning)),
                ]))),
              const SizedBox(width: 16),
              FilledButton.icon(key: const ValueKey('map-way'), style: FilledButton.styleFrom(minimumSize: const Size(150, 50)),
                onPressed: () => open != null ? open!(directionsUrl(order)) : openExternalPage(context, '${directionsUrl(order)}'),
                icon: const Icon(Icons.navigation_outlined, size: 20), label: const Text('Yol Tarifi')),
            ]),
          ])),
        ]))));
  }
}

/// Replaced in tests: no network there.
@visibleForTesting
Widget Function(Uri url)? debugMapTile;

/// Streets from OpenStreetMap, our shop, the customer and the line between.
class DeliveryMap extends StatelessWidget {
  const DeliveryMap({super.key, required this.customer});
  final GeoPoint customer;

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.ltr, child: ClipRect(child: ColoredBox(
    color: const Color(0xffEDEBE3), child: LayoutBuilder(builder: (context, box) {
      final v = deliveryMapView(nohutShop, customer, box.maxWidth, box.maxHeight, sharp: MediaQuery.devicePixelRatioOf(context) > 1.4);
      final far = distanceText(metersBetween(nohutShop, customer));
      Widget pin(String key, ({double x, double y}) p, Color color, IconData icon) => Positioned(left: p.x - 20, top: p.y - 48, width: 40, height: 50,
        child: Stack(key: ValueKey(key), alignment: Alignment.topCenter, children: [
          Positioned(bottom: 0, child: Transform.rotate(angle: math.pi / 4, child: Container(width: 18, height: 18, margin: const EdgeInsets.only(bottom: 4),
            decoration: BoxDecoration(color: color, border: Border.all(color: Colors.white, width: 2))))),
          Container(width: 40, height: 40, decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 5, offset: Offset(0, 2))]), child: Icon(icon, color: Colors.white, size: 21)),
        ]));
      return Stack(clipBehavior: Clip.hardEdge, children: [
        for (final t in v.tiles) Positioned(left: t.left, top: t.top, width: t.size + .5, height: t.size + .5,
          child: debugMapTile?.call(t.url) ?? Image.network('${t.url}', fit: BoxFit.fill, gaplessPlayback: true, excludeFromSemantics: true,
            headers: const {'User-Agent': 'NohutFalafelPOS/2'}, errorBuilder: (_, _, _) => const SizedBox.shrink())),
        Positioned.fill(child: CustomPaint(key: const ValueKey('map-line'), painter: _Way(Offset(v.shop.x, v.shop.y), Offset(v.customer.x, v.customer.y)))),
        pin('map-shop', v.shop, NohutBrand.green, Icons.storefront),
        pin('map-customer', v.customer, const Color(0xffB3261E), Icons.home),
        Positioned(left: (v.shop.x + v.customer.x) / 2 - 60, top: (v.shop.y + v.customer.y) / 2 - 16, width: 120, child: Center(child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3), decoration: BoxDecoration(color: const Color(0xffA87C24), borderRadius: BorderRadius.circular(17),
            border: Border.all(color: Colors.white, width: 2)), child: Text(far, style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 16, height: 1.3, color: Colors.white))))),
        Positioned(right: 0, bottom: 0, child: Container(color: const Color(0xccFFFFFF), padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          child: const Text('© OpenStreetMap', style: TextStyle(fontSize: 11, height: 1.3, color: Color(0xff444444))))),
      ]);
    }))));
}

class _Way extends CustomPainter {
  const _Way(this.from, this.to);
  final Offset from, to;
  @override
  void paint(Canvas canvas, Size size) {
    final white = Paint()..color = Colors.white..strokeWidth = 8..strokeCap = StrokeCap.round;
    final green = Paint()..color = const Color(0xff143C2A)..strokeWidth = 5..strokeCap = StrokeCap.round;
    canvas.drawLine(from, to, white);
    final length = (to - from).distance;
    for (var at = 0.0; at <= length; at += 11) {
      final p = Offset.lerp(from, to, length == 0 ? 0 : at / length)!;
      canvas.drawLine(p, p.translate(.1, 0), green);
    }
  }
  @override
  bool shouldRepaint(_Way old) => old.from != from || old.to != to;
}
