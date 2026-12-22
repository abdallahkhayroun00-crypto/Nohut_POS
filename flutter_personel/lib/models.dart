import 'package:nohut_core/dish_options.dart';

import 'pos_api.dart';

/// What is in a dish: `{tr: …}` on the restaurant Wi-Fi, plain text from the cloud.
String dishText(Object? description) => '${description is Map ? description['tr'] ?? '' : description ?? ''}'.trim();

/// "Falafel Dürüm · Çıkar: Nane · Acısız" for one product of a menu.
String menuPartText(Json part) => [
  '${part['name'] ?? 'Ürün'}',
  if (part['removed'] case final List r when r.isNotEmpty) 'Çıkar: ${r.join(', ')}',
  if ('${part['note'] ?? ''}'.trim().isNotEmpty) '${part['note']}'.trim(),
].join(' · ');

class CartEntry {
  CartEntry(this.product, {this.qty = 1, this.note = '', this.removed = const [], List<Json>? parts})
      : parts = parts ?? [for (final p in rows(product['components'])) {...p, 'note': '', 'removed': <String>[]}];

  final Json product;
  int qty;
  String note;
  List<String> removed;

  /// The products of a campaign, each with its own note and removals.
  final List<Json> parts;

  int get productId => product['id'] as int;
  String get name => '${product['name'] ?? 'Ürün'}';
  int get baseCents => asCents(product['price']);

  /// Yarım porsiyon / İndirim %, worked out from the note as Nohut POS does.
  int get adjustmentCents => priceOfNote(note).delta(baseCents);
  static int partDelta(Json p) => priceOfNote('${p['note']}').delta(asCents(p['price']));
  int get unitCents => parts.fold(baseCents + adjustmentCents, (n, p) => n + partDelta(p));
  int get totalCents => qty * unitCents;
  bool get plain => note.isEmpty && removed.isEmpty && parts.every((p) => p['note'] == '' && (p['removed'] as List).isEmpty);

  /// Older menu copies have no slots: then the menu is sent as it is.
  bool get partsEditable => parts.isNotEmpty && parts.every((p) => p['slot'] is int && p['productId'] is int);

  Json asOrderLine() => {
    'productId': productId,
    'qty': qty,
    'expectedPriceCents': baseCents,
    'note': note,
    'removed': removed,
    if (adjustmentCents != 0) 'adjustmentCents': adjustmentCents,
    if (partsEditable) 'components': [for (final p in parts) {
      'slot': p['slot'], 'productId': p['productId'], 'qty': 1, 'removed': p['removed'], 'note': p['note'],
      if (partDelta(p) != 0) 'adjustmentCents': partDelta(p),
    }],
  };
}

String orderLabel(Json o) {
  final day = '${o['dailyNumber'] ?? o['id'] ?? '—'}';
  final source = '${o['source'] ?? 'Masa'}';
  final place = source == 'Masa' ? 'Masa ${o['table'] ?? '—'}' : source;
  return '#$day · $place';
}

/// Windows menu category keys (`localMenu[].category`) and their Turkish
/// labels, in the Windows composer's order. Unknown keys keep their text.
const menuCategoryLabels = <String, String>{
  'campaign': 'Kampanyalar',
  'wrap': 'Dürümler',
  'plate': 'Porsiyonlar',
  'meze': 'Mezeler',
  'fatte': 'Fatte',
  'side': 'Diğer',
  'salad': 'Salatalar',
  'dessert': 'Tatlılar',
  'drink': 'İçecekler',
};

String menuCategoryLabel(String key) => menuCategoryLabels[key] ?? key;

/// Category keys present in [products], Windows order first, unknown last.
List<String> menuCategoriesOf(Iterable<Json> products) {
  final present = {for (final p in products) '${p['category'] ?? p['group'] ?? 'Diğer'}'};
  return [
    for (final k in menuCategoryLabels.keys) if (present.contains(k)) k,
    ...present.where((k) => !menuCategoryLabels.containsKey(k)).toList()..sort(),
  ];
}

List<Json> orderLines(Json order) => [
  for (final batch in rows(order['batches']))
    for (final line in rows(batch['lines']))
      if (line['voided'] != true && line['correction'] != true) line,
];

int orderTotal(Json order) {
  final stored = order['totalCents'];
  if (stored is int) return stored;
  return orderLines(order).fold(0, (sum, line) =>
      sum + asCents(line['price']) * ((line['qty'] as num?)?.toInt() ?? 0));
}
