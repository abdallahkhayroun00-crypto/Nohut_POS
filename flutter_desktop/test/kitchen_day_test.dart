// Owner 2026-12-24: "how many falafel today, and how many dürüm". Synthetic data.
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_core/kitchen_count.dart';
import 'package:nohut_falafel_desktop/kitchen_day.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/product_links.dart';

Json _line(int id, String name, int qty, {String? note, List<Json>? parts, bool voided = false}) => {
  'productId': id, 'name': name, 'price': 100, 'qty': qty, 'note': ?note, 'components': ?parts, if (voided) 'voided': true};
Json _order(int id, String source, String at, List<Json> lines, {bool cancelled = false}) =>
  {'id': id, 'source': source, 'createdAt': at, 'cancelled': cancelled, 'batches': [{'createdAt': at, 'lines': lines}]};
Json _tgo(String id, String status, List<Json> lines) =>
  {'id': id, 'packageId': id, 'source': 'Trendyol Go', 'status': status, 'createdAt': '2026-12-22T11:00:00Z', 'lines': lines};

Json kitchenState() => {
  'settings': <String, dynamic>{},
  'localMenu': [
    {'id': 0, 'name': 'Falafel Dürüm', 'category': 'wrap', 'price': 140, 'description': {'tr': 'Falafel, humus, marul'}},
    {'id': 1, 'name': 'Patates Dürüm', 'category': 'wrap', 'price': 140, 'description': {'tr': 'Patates, humus'}},
    {'id': 5, 'name': 'Falafel Porsiyon', 'category': 'plate', 'price': 200, 'description': {'tr': '6 adet falafel, humus'}},
    {'id': 29, 'name': 'Falafel Salatası', 'category': 'salad', 'price': 200, 'description': {'tr': 'Falafelli salata'}},
    {'id': 98, 'name': 'Falafel Kasesi', 'category': 'salad', 'price': 200, 'description': {'tr': 'Falafelli kase'}},
    {'id': 53, 'name': '1 Adet Falafel', 'category': 'side', 'price': 15, 'description': {'tr': '1 adet çıtır falafel'}},
  ],
  'internalMenu': <Json>[],
  'orders': [
    _order(1, 'Masa', '2026-12-22T09:00:00Z', [_line(0, 'Falafel Dürüm', 2), _line(5, 'Falafel Porsiyon', 1, note: 'Yarım porsiyon'),
      _line(1, 'Patates Dürüm', 1), _line(0, 'Falafel Dürüm', 9, voided: true)]),
    _order(2, 'Gel-Al', '2026-12-22T09:30:00Z', [_line(-5, 'Menü', 2, parts: [{'productId': 0, 'name': 'Falafel Dürüm', 'price': 100, 'qty': 1}])]),
    _order(3, 'Masa', '2026-12-22T10:00:00Z', [_line(0, 'Falafel Dürüm', 9)], cancelled: true),
    _order(4, 'Masa', '2026-12-21T09:00:00Z', [_line(0, 'Falafel Dürüm', 2)]),
    _order(5, 'Masa', '2026-12-21T20:00:00Z', [_line(0, 'Falafel Dürüm', 5)]),
    _order(6, 'Masa', '2026-12-15T09:00:00Z', [_line(53, '1 Adet Falafel', 4)]),
  ],
  'trendyolGoOrders': [
    _tgo('t1', 'Picking', [{'name': 'Falafel Dürüm', 'qty': 1}]),
    _tgo('t2', 'Created', [{'name': 'Falafel Dürüm', 'qty': 1}]),
    _tgo('t3', 'Cancelled', [{'name': 'Falafel Dürüm', 'qty': 1}]),
    _tgo('t4', 'Delivered', [{'name': 'İkili Dürüm Menü', 'qty': 1}]),
  ],
};

void main() {
  test('falafel per dish: menu text, name, table, and honest about the rest', () {
    expect(falafelIn(id: 5, name: 'Falafel Porsiyon', text: '6 adet falafel, humus'), 6);
    expect(falafelIn(id: 53, name: '1 Adet Falafel', text: '1 adet çıtır falafel'), 1);
    expect(falafelIn(id: 3, name: 'Patatesli Patlıcanlı Falafel Dürüm', text: 'Patates, falafel'), 3);
    expect(falafelIn(id: 29, name: 'Falafel Salatası', text: 'Falafelli salata'), 6);
    expect(falafelIn(id: 98, name: 'Falafel Kasesi', text: 'Falafelli kase'), isNull);
    expect(falafelIn(id: 1, name: 'Patates Dürüm', text: 'Patates'), 0);
  });

  test('today with online, half portions and campaigns; yesterday and last week until this minute', () {
    final s = kitchenState();
    var k = kitchenDay(s, '2026-12-22');
    // Masa 2×4 + half of 6 + campaign 2×4 + Trendyol being prepared 4.
    expect(k.falafel, 8 + 3 + 8 + 4);
    expect(k.wraps, 2 + 1 + 2 + 1);
    expect((k.onlineFalafel, k.onlineWraps, k.unlinked), (4, 1, 1));
    expect(k.yesterday(13 * 60), (falafel: 8, wraps: 2));
    expect(k.yesterday(24 * 60), (falafel: 28, wraps: 7));
    expect(k.weekAgo(13 * 60), (falafel: 4, wraps: 0));
    // Whole days before, with last week next to them; two weeks are kept.
    expect(k.on('2026-12-21'), (falafel: 28, wraps: 7, onlineFalafel: 0, onlineWraps: 0));
    expect(k.on('2026-12-15')!.falafel, 4);
    expect((k.on('2026-12-20')!.falafel, k.on('2026-12-08')!.falafel, k.on('2026-12-07')), (0, 0, null));
    expect(k.on('2026-12-22')!.falafel, k.falafel);
    // An older Nohut POS sends no history: yesterday is still known.
    final old = KitchenDay.parse({...k.toJson()}..remove('history'))!;
    expect(old.on('2026-12-21'), (falafel: 28, wraps: 7, onlineFalafel: null, onlineWraps: null));
    expect((old.on('2026-12-15')!.falafel, old.on('2026-12-20')), (4, null));
    // The owner's link of the online name counts at once.
    saveProductLink(s, 'Trendyol Go', 'İkili Dürüm Menü', const ProductLink({0: 2}));
    k = kitchenDay(s, '2026-12-22');
    expect((k.onlineFalafel, k.onlineWraps, k.unlinked), (12, 3, 0));
    asMaps(s['orders']).first['batches'][0]['lines'].add(_line(98, 'Falafel Kasesi', 1));
    expect(kitchenDay(s, '2026-12-22').unknown, ['Falafel Kasesi']);
    expect(KitchenDay.parse(k.toJson())!.toJson(), k.toJson());
  });

  test('all six plates and four fatte: servings, history, linked online, campaigns and legacy payload', () {
    final state = kitchenState();
    final menu = asMaps(state['localMenu']);
    const names = {6: 'Vegan Özel Tabağı', 7: 'Nohut Özel Tabağı', 8: 'Beyrut Tabağı',
      9: 'Bakla Tabağı', 10: 'Yoğurtlu Bakla Tabağı', 11: 'Tereyağlı Fatte',
      12: 'Patlıcanlı Fatte', 13: 'Tereyağında Kuruyemişli Fatte', 14: 'Kavurmalı Fatte'};
    state['localMenu'] = [...menu, for (final e in names.entries)
      {'id': e.key, 'name': e.value, 'category': e.key <= 10 ? 'plate' : 'fatte', 'price': 100}];
    final orders = asMaps(state['orders']);
    state['orders'] = [...orders,
      _order(101, 'Masa', '2026-12-22T10:00:00Z', [
        for (final e in names.entries) _line(e.key, e.value, 2),
        _line(6, names[6]!, 99, voided: true),
        _line(-6, 'Menü', 2, parts: [{'productId': 9, 'name': names[9], 'price': 100, 'qty': 1},
          {'productId': 11, 'name': names[11], 'price': 100, 'qty': 2}]),
      ]),
      _order(102, 'Masa', '2026-12-22T10:00:00Z', [_line(12, names[12]!, 99)], cancelled: true),
      _order(103, 'Gel-Al', '2026-12-21T09:00:00Z', [_line(9, names[9]!, 3), _line(11, names[11]!, 2)]),
      _order(104, 'Masa', '2026-12-21T20:00:00Z', [_line(14, names[14]!, 4)]),
      _order(105, 'Masa', '2026-12-15T09:00:00Z', [_line(10, names[10]!, 1)]),
    ];
    state['trendyolGoOrders'] = [...asMaps(state['trendyolGoOrders']),
      _tgo('p1', 'Picking', [{'name': 'Online tabak ve fatte', 'qty': 2}]),
      _tgo('p2', 'Created', [{'name': 'Online tabak ve fatte', 'qty': 10}]),
      _tgo('p3', 'Cancelled', [{'name': 'Online tabak ve fatte', 'qty': 10}]),
    ];
    saveProductLink(state, 'Trendyol Go', 'Online tabak ve fatte', const ProductLink({9: 1, 12: 2}));
    final k = kitchenDay(state, '2026-12-22'), d = k.dishes!;
    // Original half portion = one plate; 5 others × 2, campaign 2,
    // online 2; 4 fatte × 2, campaign 4, online 4.
    expect(d.totals, (portions: 15, fatte: 16, onlinePortions: 2, onlineFatte: 4));
    expect(d.yesterday(13 * 60), (portions: 3, fatte: 2));
    expect(d.yesterday(1440), (portions: 3, fatte: 6));
    expect(d.weekAgo(13 * 60), (portions: 1, fatte: 0));
    expect(d.on('2026-12-21')!.fatte, 6);
    expect(d.on('2026-12-20')!.portions, 0);
    expect(d.on('2026-12-07'), isNull);
    expect(KitchenDay.parse(k.toJson())!.dishes!.toJson(), d.toJson());
    final legacy = KitchenDay.parse({...k.toJson()}..remove('dishes'))!;
    expect(legacy.dishes, isNull);
    expect(legacy.falafel, k.falafel);
    expect(legacy.wraps, k.wraps);
    expect(legacy.yesterday(13 * 60), k.yesterday(13 * 60));
  });
}
