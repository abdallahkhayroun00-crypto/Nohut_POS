/// Orders that take too long and tables that stay open too long (owner
/// 2026-12-22): the limits are the owner's, kept in Ayarlar › Bildirimler.
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'notice.dart' show NoticeTone;
import 'order_reporting.dart' show displayOrderNumber;
import 'pos_logic.dart';
import 'tables_panel.dart' show durationLabel, openMinutes;
import 'trendyol_go_readonly.dart' show tgoOrders;

const lateOrderAlertKey = 'lateOrderAlert', lateOrderMinutesKey = 'lateOrderMinutes',
    lateOnlineMinutesKey = 'lateOnlineMinutes', tableAlertKey = 'tableTimeAlert',
    tableWarnMinutesKey = 'tableWarnMinutes', tableLongMinutesKey = 'tableLongMinutes';

class WatchLimits {
  const WatchLimits({this.lateOn = true, this.order = 20, this.online = 25,
    this.tableOn = true, this.warn = 60, this.long = 90});
  final bool lateOn, tableOn;
  final int order, online, warn, long;

  static WatchLimits of(Map state) {
    final s = state['settings'] as Map? ?? const {};
    int n(String key, int fallback) => s[key] is int && s[key] as int > 0 ? s[key] as int : fallback;
    final warn = n(tableWarnMinutesKey, 60), long = n(tableLongMinutesKey, 90);
    return WatchLimits(lateOn: s[lateOrderAlertKey] != false, order: n(lateOrderMinutesKey, 20),
      online: n(lateOnlineMinutesKey, 25), tableOn: s[tableAlertKey] != false,
      // Red can never come before orange.
      warn: warn, long: long < warn ? warn : long);
  }
}

/// How a table looks after [minutes]: 0 normal, 1 orange, 2 red.
int tableHeat(WatchLimits l, int minutes) =>
    !l.tableOn || minutes < l.warn ? 0 : minutes < l.long ? 1 : 2;

class WatchItem {
  const WatchItem({required this.key, required this.title, required this.minutes, required this.order,
    this.online = false, this.table = false});
  /// Stable per order and per round: added products start a new wait.
  final String key, title;
  final int minutes;
  final Json order;
  final bool online, table;
}

/// Older waits are forgotten slips, not a kitchen that is late.
const _forgotten = 180;

int? _waited(Object? from, DateTime now) {
  final at = DateTime.tryParse('$from');
  return at == null ? null : now.toUtc().difference(at.toUtc()).inMinutes;
}

/// Orders not handed over in time, longest wait first.
List<WatchItem> lateOrders(Json state, DateTime now, {WatchLimits? limits}) {
  final l = limits ?? WatchLimits.of(state);
  if (!l.lateOn) return const [];
  final items = <WatchItem>[];
  for (final o in asMaps(state['orders'])) {
    if (!const {'Masa', 'Gel-Al'}.contains(o['source']) || o['closed'] == true || o['cancelled'] == true ||
        o['serviceStatus'] != 'Hazırlanıyor' || o['deliveredAt'] != null || activeLines(o).isEmpty) continue;
    final from = o['serviceStartedAt'] ?? o['createdAt'];
    final m = _waited(from, now);
    if (m == null || m < l.order || m > _forgotten) continue;
    final name = o['customer'] is Map ? '${(o['customer'] as Map)['name'] ?? ''}'.trim() : '';
    items.add(WatchItem(key: 'late-${o['id']}-$from', minutes: m, order: o,
      title: o['source'] == 'Masa' ? 'Masa ${o['table']}'
          : 'Gel-Al #${displayOrderNumber(o)}${name.isEmpty ? '' : ' · $name'}'));
  }
  for (final o in tgoOrders(state)) {
    if (o['testPackage'] == true || !const {'Created', 'Picking'}.contains(o['status'])) continue;
    final m = _waited(o['createdAt'], now);
    if (m == null || m < l.online || m > _forgotten) continue;
    items.add(WatchItem(key: 'late-tgo-${o['packageId']}', minutes: m, order: o, online: true,
      title: 'Trendyol Go #${o['orderCode'] ?? o['packageId']}'));
  }
  return items..sort((a, b) => b.minutes.compareTo(a.minutes));
}

/// Tables past the red limit. A paid table is only waiting to be closed.
List<WatchItem> longTables(Json state, DateTime now, {WatchLimits? limits}) {
  final l = limits ?? WatchLimits.of(state);
  if (!l.tableOn) return const [];
  return [
    for (final o in asMaps(state['orders']))
      if (o['source'] == 'Masa' && o['closed'] != true && o['cancelled'] != true &&
          o['tableReleased'] != true && orderDueCents(o) > 0)
        if (openMinutes(o, now) case final m when m >= l.long && m <= 24 * 60)
          WatchItem(key: 'table-${o['id']}', title: 'Masa ${o['table']}', minutes: m, order: o, table: true),
  ]..sort((a, b) => b.minutes.compareTo(a.minutes));
}

/// Remembers what already rang and what the owner put away. In memory only:
/// after a restart an order that is still late may ring once more.
class ServiceWatch {
  final _rang = <String>{}, _hidden = <String>{};

  List<WatchItem> visible(Json state, DateTime now) {
    final l = WatchLimits.of(state);
    return [
      for (final i in [...lateOrders(state, now, limits: l), ...longTables(state, now, limits: l)])
        if (!_hidden.contains(i.key)) i,
    ];
  }

  /// Items not yet announced; each is returned once.
  List<WatchItem> fresh(Json state, DateTime now) =>
      [for (final i in visible(state, now)) if (_rang.add(i.key)) i];

  void hide(WatchItem item) => _hidden.add(item.key);
}

/// The warning above every page while something waits too long.
class ServiceWatchBanner extends StatelessWidget {
  const ServiceWatchBanner({super.key, required this.items, required this.onOpen, required this.onDelivered,
    required this.onHide});
  final List<WatchItem> items;
  final ValueChanged<WatchItem> onOpen, onDelivered, onHide;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final late = items.where((i) => !i.table).length;
    final title = late == 0 ? '${items.length} masa uzun süredir açık' : '$late sipariş gecikti';
    return Container(
      key: const ValueKey('service-watch'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(26, 10, 18, 10),
      decoration: const BoxDecoration(color: NohutBrand.dangerSoft,
        border: Border(bottom: BorderSide(color: NohutBrand.danger, width: 1.4))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.timer_outlined, color: NohutBrand.danger, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
            color: NohutBrand.danger))),
        ]),
        for (final i in items.take(3))
          Row(children: [
            const SizedBox(width: 28),
            Expanded(child: Text.rich(TextSpan(children: [
              TextSpan(text: i.title, style: const TextStyle(fontWeight: FontWeight.w800)),
              TextSpan(text: i.table ? ' · ${durationLabel(i.minutes)} açık' : ' · ${durationLabel(i.minutes)} bekliyor'),
            ]), maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: NohutBrand.ink))),
            TextButton(key: ValueKey('watch-open-${i.key}'), onPressed: () => onOpen(i),
              child: Text(i.table ? 'Masayı Aç' : 'Siparişi Aç')),
            if (!i.table && !i.online) TextButton(key: ValueKey('watch-done-${i.key}'),
              onPressed: () => onDelivered(i), child: const Text('Teslim Edildi')),
            IconButton(key: ValueKey('watch-hide-${i.key}'), tooltip: 'Bu uyarıyı kapat',
              onPressed: () => onHide(i), icon: const Icon(Icons.close, size: 18)),
          ]),
        if (items.length > 3) Padding(padding: const EdgeInsets.only(left: 28, top: 2),
          child: Text('ve ${items.length - 3} tane daha', style: Ledger.small)),
      ]),
    );
  }
}

/// Ayarlar › Bildirimler: both warnings with their limits.
class ServiceWatchSettings extends StatelessWidget {
  const ServiceWatchSettings({super.key, required this.state, required this.save});
  final Json state;
  final void Function(String key, Object value) save;

  Widget _minutes(String key, String label, String note, int value, List<int> choices, {bool rule = true}) =>
    LedgerLine(label: label, note: note, rule: rule, trailing: DropdownButton<int>(
      key: ValueKey(key), value: value, underline: const SizedBox.shrink(),
      items: [for (final m in {...choices, value}.toList()..sort()) DropdownMenuItem(value: m, child: Text('$m dk'))],
      onChanged: (v) { if (v != null) save(key, v); }));

  @override
  Widget build(BuildContext context) {
    final l = WatchLimits.of(state);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerLine(label: 'Geciken sipariş uyarısı',
        note: 'Teslim edilmeyen sipariş için kırmızı uyarı çıkar, ses bir kez çalar.',
        trailing: Switch.adaptive(key: const ValueKey(lateOrderAlertKey), value: l.lateOn,
          onChanged: (v) => save(lateOrderAlertKey, v))),
      if (l.lateOn) ...[
        _minutes(lateOrderMinutesKey, 'Masa / Gel-Al', 'Bu süreden sonra gecikmiş sayılır.', l.order,
          const [10, 15, 20, 25, 30, 40]),
        _minutes(lateOnlineMinutesKey, 'Trendyol Go', 'Hazır olana kadar geçen süre.', l.online,
          const [10, 15, 20, 25, 30, 40]),
      ],
      LedgerLine(label: 'Uzun süren masa rengi', rule: l.tableOn,
        note: 'Hesabı ödenmemiş masa önce turuncu, sonra kırmızı olur.',
        trailing: Switch.adaptive(key: const ValueKey(tableAlertKey), value: l.tableOn,
          onChanged: (v) => save(tableAlertKey, v))),
      if (l.tableOn) ...[
        _minutes(tableWarnMinutesKey, 'Turuncu', 'Masa açıldıktan sonra.', l.warn, const [30, 45, 60, 75, 90]),
        _minutes(tableLongMinutesKey, 'Kırmızı', 'Bu süreden sonra uyarı da çıkar.', l.long,
          const [60, 75, 90, 120, 150, 180], rule: false),
        if (l.long == l.warn) const NohutNote('Kırmızı süresi turuncudan uzun olmalı; şu an ikisi aynı anda başlıyor.',
          tone: NoticeTone.warning),
      ],
    ]);
  }
}
