/// Stock (owner 2026-12-22): every order takes its ingredients off. What is
/// left is always counted from the orders themselves (last count + bought −
/// waste − used), so a cancelled or edited order corrects it by itself.
/// Amounts are the owner's own; nothing is assumed for a dish without one.
library;

import 'pos_logic.dart';
import 'product_links.dart';

const stockUnits = ['g', 'ml', 'adet'];

class StockItem {
  const StockItem({required this.id, required this.name, required this.unit, required this.warnAt,
    required this.left, required this.usedPerDay, required this.counted});
  final int id;
  final String name, unit;
  final num warnAt, left;
  /// Average of the last seven days.
  final double usedPerDay;
  /// False until a first count or purchase was written.
  final bool counted;
  bool get low => counted && left <= warnAt;
  int? get daysLeft => !counted || usedPerDay <= 0 ? null : (left <= 0 ? 0 : (left / usedPerDay).floor());
}

Json stockState(Json state) => state['stock'] is Map ? Map<String, dynamic>.from(state['stock'] as Map) : <String, dynamic>{};
Json _write(Json state) => (state['stock'] is Map ? state['stock'] as Map : state['stock'] = <String, dynamic>{}) as Json;

/// Product id → ingredient id → amount in one portion.
Map<int, Map<int, num>> stockRecipes(Json state) => {
  for (final r in asMaps(stockState(state)['recipes']))
    if (r['productId'] is int)
      r['productId'] as int: {for (final p in asMaps(r['parts'])) if (p['item'] is int && p['qty'] is num) p['item'] as int: p['qty'] as num},
};

/// "1.500 g" → "1,5 kg".
String stockAmount(num value, String unit) {
  String n(num v) {
    final s = (v * 100).round() / 100;
    return (s == s.roundToDouble() ? '${s.round()}' : '$s').replaceAll('.', ',');
  }
  if (unit == 'g' && value.abs() >= 1000) return '${n(value / 1000)} kg';
  if (unit == 'ml' && value.abs() >= 1000) return '${n(value / 1000)} L';
  return '${n(value)} $unit';
}

/// "1,5 kg", "500", "2 L" in the ingredient's own unit; null when unreadable.
num? parseStockAmount(String text, String unit) {
  final m = RegExp(r'^(\d+(?:[.,]\d+)?)\s*(kg|g|gr|l|lt|ml|adet)?$').firstMatch(text.trim().toLowerCase());
  if (m == null) return null;
  final v = num.parse(m[1]!.replaceAll(',', '.'));
  return switch ((unit, m[2])) {
    (_, null) || ('g', 'g' || 'gr') || ('ml', 'ml') || ('adet', 'adet') => v,
    ('g', 'kg') || ('ml', 'l' || 'lt') => v * 1000,
    _ => null,
  };
}

List<StockItem> stockItems(Json state, {DateTime? now}) {
  final s = stockState(state), clock = (now ?? DateTime.now()).toUtc(), week = clock.subtract(const Duration(days: 7));
  final items = asMaps(s['items']);
  if (items.isEmpty) return const [];
  final from = <int, DateTime>{}, left = <int, num>{}, used = <int, num>{};
  final moves = asMaps(s['moves'])..sort((a, b) => '${a['at']}'.compareTo('${b['at']}'));
  for (final m in moves) {
    final id = m['item'], at = DateTime.tryParse('${m['at']}')?.toUtc(), qty = m['qty'];
    if (id is! int || at == null || qty is! num) continue;
    if (m['kind'] == 'count' || !from.containsKey(id)) from[id] = at;
    left[id] = m['kind'] == 'count' ? qty : (left[id] ?? 0) + (m['kind'] == 'waste' ? -qty : qty);
  }
  final recipes = stockRecipes(state);
  if (recipes.isNotEmpty) {
    for (final p in countedProducts(state)) {
      final parts = recipes[p.productId];
      if (parts == null) continue;
      for (final e in parts.entries) {
        final amount = e.value * p.qty * (p.line.half ? .5 : 1), start = from[e.key];
        if (start != null && p.line.at.isAfter(start)) left[e.key] = (left[e.key] ?? 0) - amount;
        if (p.line.at.isAfter(week) && !p.line.at.isAfter(clock)) used[e.key] = (used[e.key] ?? 0) + amount;
      }
    }
  }
  return [
    for (final i in items)
      if (i['id'] is int && i['removed'] != true)
        StockItem(id: i['id'] as int, name: '${i['name']}', unit: stockUnits.contains(i['unit']) ? '${i['unit']}' : 'adet',
          warnAt: i['warnAt'] is num ? i['warnAt'] as num : 0, left: left[i['id']] ?? 0,
          usedPerDay: (used[i['id']] ?? 0) / 7, counted: from.containsKey(i['id'])),
  ]..sort((a, b) => a.low != b.low ? (a.low ? -1 : 1) : a.name.compareTo(b.name));
}

List<StockItem> lowStock(Json state, {DateTime? now}) => [for (final i in stockItems(state, now: now)) if (i.low) i];

int saveStockItem(Json state, {int? id, required String name, required String unit, required num warnAt}) {
  final clean = name.trim(), items = _write(state).putIfAbsent('items', () => <dynamic>[]) as List;
  if (clean.isEmpty) throw const FormatException('Malzeme adını girin.');
  if (!stockUnits.contains(unit)) throw const FormatException('Birim seçin.');
  if (warnAt < 0) throw const FormatException('Uyarı miktarı geçersiz.');
  if (asMaps(items).any((i) => i['id'] != id && i['removed'] != true && foldName('${i['name']}') == foldName(clean))) {
    throw const FormatException('Bu malzeme zaten var.');
  }
  if (id != null) {
    final row = items.whereType<Map>().firstWhere((i) => i['id'] == id, orElse: () => throw const FormatException('Malzeme bulunamadı.'));
    final used = asMaps(stockState(state)['moves']).any((m) => m['item'] == id) ||
        stockRecipes(state).values.any((r) => r.containsKey(id));
    if (row['unit'] != unit && used) throw const FormatException('Kullanılan malzemenin birimi değişmez. Yeni malzeme ekleyin.');
    row..['name'] = clean..['unit'] = unit..['warnAt'] = warnAt;
    return id;
  }
  final next = asMaps(items).fold<int>(0, (n, i) => i['id'] is int && i['id'] as int > n ? i['id'] as int : n) + 1;
  items.add({'id': next, 'name': clean, 'unit': unit, 'warnAt': warnAt});
  return next;
}

/// Kept with its history; only no longer shown or counted.
void removeStockItem(Json state, int id) {
  for (final i in (_write(state)['items'] as List? ?? const []).whereType<Map>()) {
    if (i['id'] == id) i['removed'] = true;
  }
  for (final r in (_write(state)['recipes'] as List? ?? const []).whereType<Map>()) {
    (r['parts'] as List).removeWhere((p) => p is Map && p['item'] == id);
  }
}

/// [kind]: count (what is really there), buy, waste.
void addStockMove(Json state, {required int item, required String kind, required num qty, String note = '', DateTime? at}) {
  if (!const {'count', 'buy', 'waste'}.contains(kind)) throw const FormatException('İşlem geçersiz.');
  if (!qty.isFinite || qty < 0 || kind != 'count' && qty == 0) throw const FormatException('Miktarı girin.');
  final moves = _write(state).putIfAbsent('moves', () => <dynamic>[]) as List;
  moves.add({'item': item, 'kind': kind, 'qty': qty, 'at': (at ?? DateTime.now()).toUtc().toIso8601String(), if (note.trim().isNotEmpty) 'note': note.trim()});
  // Only what happened since the last count matters; keep a long history.
  if (moves.length > 3000) moves.removeRange(0, moves.length - 3000);
}

void saveRecipe(Json state, int productId, Map<int, num> parts) {
  final recipes = _write(state).putIfAbsent('recipes', () => <dynamic>[]) as List;
  recipes.removeWhere((r) => r is Map && r['productId'] == productId);
  final kept = [for (final e in parts.entries) if (e.value > 0) {'item': e.key, 'qty': e.value}];
  if (kept.isNotEmpty) recipes.add({'productId': productId, 'parts': kept});
}
