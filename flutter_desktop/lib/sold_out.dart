/// "Bugün tükendi" (owner 2026-12-22): not sold for the rest of the Istanbul
/// day, back by itself tomorrow. The QR menu's own Tükendi is separate.
library;

import 'order_reporting.dart' show istanbulDay;
import 'pos_logic.dart';

const soldOutTodayKey = 'soldOutToday';

Set<int> soldOutToday(Json state, {DateTime? now}) {
  final s = (state['settings'] as Map?)?[soldOutTodayKey];
  if (s is! Map || s['day'] != istanbulDay(now ?? DateTime.now()) || s['ids'] is! List) return const {};
  return {for (final id in s['ids'] as List) if (id is int) id};
}

void setSoldOutToday(Json state, int id, bool out, {DateTime? now}) {
  final ids = {...soldOutToday(state, now: now)};
  out ? ids.add(id) : ids.remove(id);
  (state.putIfAbsent('settings', () => <String, dynamic>{}) as Map)[soldOutTodayKey] =
      {'day': istanbulDay(now ?? DateTime.now()), 'ids': ids.toList()..sort()};
}

/// A product, or a campaign that holds a sold-out product.
bool isSoldOut(Set<int> out, Map product) =>
    out.contains(product['id']) || asMaps(product['components']).any((c) => out.contains(c['productId']));
