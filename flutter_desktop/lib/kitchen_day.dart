/// "Bugün kaç falafel, kaç dürüm" (owner 2026-12-24): everything the kitchen
/// made, Masa, Gel-Al and online. Online names count through the links of the
/// Eşleştirme page; Yemeksepeti and Migros once their report is imported.
library;

import 'package:nohut_core/kitchen_count.dart';
import 'package:nohut_core/dish_options.dart' show isWrap;

import 'campaign_menu.dart' show campaignText;
import 'order_reporting.dart' show istanbulDay;
import 'overview_metrics.dart' show istanbulMinuteOfDay, shiftDay;
import 'pos_logic.dart';
import 'product_links.dart';

KitchenDay kitchenDay(Json state, String day) {
  final links = ProductLinks(state), past = {shiftDay(day, -1): <int, (int, int)>{}, shiftDay(day, -7): <int, (int, int)>{}};
  // Two weeks: the card goes back one, each day compared with the week before.
  final history = {for (var i = 1; i <= KitchenDay.daysBack * 2; i++) shiftDay(day, -i): (0, 0, 0, 0)};
  const emptyDishes = (portions: 0, fatte: 0, onlinePortions: 0, onlineFatte: 0);
  final dishHistory = {for (final d in history.keys) d: emptyDishes};
  final dishPast = {for (final d in past.keys) d: <int, (int, int)>{}};
  var dishes = emptyDishes;
  DishTotals addDishes(DishTotals old, int portions, int fatte, bool online) => (
    portions: old.portions + portions, fatte: old.fatte + fatte,
    onlinePortions: old.onlinePortions + (online ? portions : 0),
    onlineFatte: old.onlineFatte + (online ? fatte : 0));
  var falafel = 0, wraps = 0, onlineFalafel = 0, onlineWraps = 0, unlinked = 0;
  final unknown = <String>{};
  for (final p in countedProducts(state, links: links, made: true, days: {day, ...history.keys})) {
    final sold = istanbulDay(p.line.at), today = sold == day, online = !const {'Masa', 'Gel-Al'}.contains(p.line.channel);
    if (!p.linked) { if (today) unlinked += p.qty; continue; }
    final product = links.byId[p.productId];
    final name = '${product?['name'] ?? p.line.name}';
    final each = falafelIn(id: p.productId, name: name, text: campaignText(product?['description']));
    if (each == null && today) unknown.add(name);
    // Half a portion has half of the falafel, never half a piece.
    final pieces = (p.line.half ? ((each ?? 0) + 1) ~/ 2 : each ?? 0) * p.qty;
    final rolls = isWrap(name, product?['category']) ? p.qty : 0;
    // Count prepared servings, not ingredients: half portions still produce
    // one plated serving. Fatte is separate even if served on a plate.
    final portions = product?['category'] == 'plate' ? p.qty : 0;
    final fatte = product?['category'] == 'fatte' ? p.qty : 0;
    if (today) {
      dishes = addDishes(dishes, portions, fatte, online);
    } else if (dishHistory.containsKey(sold)) {
      dishHistory[sold] = addDishes(dishHistory[sold]!, portions, fatte, online);
      final then = dishPast[sold];
      if (then != null && (portions != 0 || fatte != 0)) {
        final at = istanbulMinuteOfDay(p.line.at), old = then[at] ?? (0, 0);
        then[at] = (old.$1 + portions, old.$2 + fatte);
      }
    }
    if (!today) {
      if (pieces == 0 && rolls == 0) continue;
      if (history[sold] case (final f, final w, final of, final ow)) {
        history[sold] = (f + pieces, w + rolls, of + (online ? pieces : 0), ow + (online ? rolls : 0));
      }
      final then = past[sold];
      if (then == null) continue;
      final at = istanbulMinuteOfDay(p.line.at), old = then[at] ?? (0, 0);
      then[at] = (old.$1 + pieces, old.$2 + rolls);
      continue;
    }
    falafel += pieces;
    wraps += rolls;
    if (online) { onlineFalafel += pieces; onlineWraps += rolls; }
  }
  List<(int, int, int)> times(Map<int, (int, int)> of) => [for (final m in of.keys.toList()..sort()) (m, of[m]!.$1, of[m]!.$2)];
  return KitchenDay(day: day, falafel: falafel, wraps: wraps, onlineFalafel: onlineFalafel, onlineWraps: onlineWraps,
    dishes: KitchenDishDay(day: day, totals: dishes, history: dishHistory,
      before: times(dishPast.values.first), lastWeek: times(dishPast.values.last)),
    unlinked: unlinked, unknown: unknown.toList()..sort(),
    before: times(past.values.first), lastWeek: times(past.values.last), history: history);
}
