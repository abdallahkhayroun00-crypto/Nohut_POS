import 'package:flutter/material.dart';

import 'pos_api.dart' show money;
import 'style.dart';

/// Platform orders that came while the person was on Mesai (owner
/// 2026-12-22). Two people on duty both see the same order, so this is shown
/// on its own and never added to the sales.
class OnlineShare extends StatelessWidget {
  const OnlineShare(this.online, {super.key, this.own = true});
  final Map online;
  final bool own;

  static int _i(Object? v) => v is num ? v.toInt() : 0;
  static const _names = {'trendyol': 'Trendyol Go', 'yemeksepeti': 'Yemeksepeti', 'migros': 'Migros Yemek'};

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final channels = [for (final c in (online['channels'] as List? ?? const [])) if (c is Map) c];
    return Container(
      key: const ValueKey('performance-online'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: nc.outline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.delivery_dining_outlined, size: 20, color: nc.heading), const SizedBox(width: 8),
          Expanded(child: Text(own ? 'Mesaimde gelen online siparişler' : 'Mesaisinde gelen online siparişler',
              style: const TextStyle(fontWeight: FontWeight.w700))),
          Text(money(_i(online['cents'])), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
        ]),
        const SizedBox(height: 4),
        Text(_i(online['orders']) == 0 ? 'Bu dönemde yok.' : '${_i(online['orders'])} sipariş',
            style: TextStyle(color: nc.muted, fontSize: 13)),
        for (final c in channels) Padding(padding: const EdgeInsets.only(top: 6), child: Row(children: [
          Expanded(child: Text(_names['${c['source']}'] ?? '${c['source']}')),
          Text('${_i(c['orders'])} · ${money(_i(c['cents']))}', style: const TextStyle(fontWeight: FontWeight.w700)),
        ])),
        const SizedBox(height: 6),
        Text('Aynı anda çalışan herkeste görünür; satış toplamına eklenmez.', style: TextStyle(color: nc.muted, fontSize: 12)),
      ]));
  }
}
