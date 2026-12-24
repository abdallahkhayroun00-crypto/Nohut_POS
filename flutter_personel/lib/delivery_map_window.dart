/// "Harita" of an order we bring ourselves (owner 2026-12-24, the first of two
/// designs): green head with the distance, the map, the address, the way and
/// the phone. The place is there only while the order is open.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:nohut_core/delivery_map.dart';
import 'package:url_launcher/url_launcher.dart';

import 'pos_api.dart' show Json;
import 'style.dart';
import 'tr.dart';
import 'week_look.dart' show fitText, weekGold, weekSoft;

Future<void> showDeliveryMap(BuildContext context, Json order) => showDialog<void>(context: context, builder: (_) => DeliveryMapWindow(order: order));

class DeliveryMapWindow extends StatelessWidget {
  const DeliveryMapWindow({super.key, required this.order, this.open});
  final Json order;
  final Future<void> Function(Uri url)? open;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, place = customerPlace(order);
    String field(String key) => '${order[key] ?? ''}'.trim();
    final phone = field('customerPhone'), address = field('deliveryAddress'), name = field('customerName'), note = field('customerNote');
    final height = MediaQuery.sizeOf(context).height;
    Future<void> go(Uri url) async {
      if (open != null) return open!(url);
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
    Widget button(String key, IconData icon, String label, Color fill, Color ink, Uri url) => Expanded(child: FilledButton.icon(
      key: ValueKey(key), onPressed: () => go(url), style: FilledButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 8),
        backgroundColor: fill, foregroundColor: ink, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      icon: Icon(icon, size: 20), label: fitText(label, const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800))));
    return Dialog(key: const ValueKey('delivery-map'), insetPadding: const EdgeInsets.all(14), clipBehavior: Clip.antiAlias, backgroundColor: nc.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: 560, maxHeight: height * .9), child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(color: nc.brandPanel, padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 4, 12), child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              fitText('#${order['dailyNumber'] ?? order['orderNumber'] ?? ''}¦', const TextStyle(fontFamily: 'Bree', fontSize: 23, height: 1.2, color: Colors.white)),
              const Text('Restoran Kuryesi', style: TextStyle(fontSize: 13.5, color: weekSoft)),
            ])),
            if (place != null) Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('${distanceText(metersBetween(nohutShop, place))}¦', key: const ValueKey('map-distance'), textDirection: TextDirection.ltr,
                style: const TextStyle(fontFamily: 'Bree', fontSize: 23, height: 1.2, color: weekGold)),
              const Text('kuş uçuşu', style: TextStyle(fontSize: 13.5, color: weekSoft)),
            ]),
            IconButton(key: const ValueKey('map-x'), tooltip: 'Kapat', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: weekSoft)),
          ])),
          if (place != null) SizedBox(height: (height * .42).clamp(200, 330), child: DeliveryMap(customer: place)),
          Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (place == null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Trendyol bu siparişin konumunu göndermedi. Yol Tarifi yazılı adresi arar.',
              key: const ValueKey('map-no-place'), style: TextStyle(fontSize: 14, color: nc.muted))),
            Container(padding: const EdgeInsetsDirectional.only(start: 12), decoration: const BoxDecoration(border: BorderDirectional(start: BorderSide(color: NohutStyle.gold, width: 4))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (name.isNotEmpty) Text('$name¦', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: nc.heading)),
                if (address.isNotEmpty) SelectionArea(child: Text('$address¦', key: const ValueKey('map-address'), style: TextStyle(fontSize: 15.5, height: 1.4, color: nc.ink))),
                if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text('${tr('Not')}: $note¦', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: nc.warning))),
              ])),
            const SizedBox(height: 14),
            Row(children: [
              button('map-way', Icons.navigation_outlined, 'Yol Tarifi', const Color(0xff143C2A), Colors.white, directionsUrl(order)),
              if (phone.isNotEmpty) ...[const SizedBox(width: 10),
                button('map-call', Icons.call_outlined, 'Telefonla Ara', NohutStyle.goldSoft, const Color(0xff143C2A), Uri(scheme: 'tel', path: phone.replaceAll(' ', '')))],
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
            headers: kIsWeb ? null : const {'User-Agent': 'NohutFalafelApp/2'}, errorBuilder: (_, _, _) => const SizedBox.shrink())),
        Positioned.fill(child: CustomPaint(key: const ValueKey('map-line'), painter: _Way(Offset(v.shop.x, v.shop.y), Offset(v.customer.x, v.customer.y)))),
        pin('map-shop', v.shop, const Color(0xff143C2A), Icons.storefront),
        pin('map-customer', v.customer, const Color(0xffB3261E), Icons.home),
        Positioned(left: (v.shop.x + v.customer.x) / 2 - 60, top: (v.shop.y + v.customer.y) / 2 - 16, width: 120, child: Center(child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3), decoration: BoxDecoration(color: const Color(0xffA87C24), borderRadius: BorderRadius.circular(17),
            border: Border.all(color: Colors.white, width: 2)), child: Text('$far¦', style: const TextStyle(fontFamily: 'Bree', fontSize: 16, height: 1.3, color: Colors.white))))),
        Positioned(right: 0, bottom: 0, child: Container(color: const Color(0xccFFFFFF), padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          child: const Text('© OpenStreetMap¦', style: TextStyle(fontSize: 10.5, height: 1.3, color: Color(0xff444444))))),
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
