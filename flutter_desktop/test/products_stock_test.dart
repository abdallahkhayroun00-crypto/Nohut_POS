import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/bulk_price.dart';
import 'package:nohut_falafel_desktop/daily_tasks.dart';
import 'package:nohut_falafel_desktop/market_prices.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/product_links.dart';
import 'package:nohut_falafel_desktop/sold_out.dart';
import 'package:nohut_falafel_desktop/stock.dart';

final now = DateTime.utc(2026, 12, 22, 12);

Json line(int id, String name, num price, int qty, {String? note, List<Json>? components, bool voided = false}) => {
  'productId': id, 'productKey': name, 'name': name, 'price': price, 'qty': qty, 'note': ?note,
  'components': ?components, if (voided) 'voided': true};
Json order(int id, String source, String at, List<Json> lines, {bool cancelled = false}) => {'id': id, 'source': source,
  'createdAt': at, 'cancelled': cancelled, 'batches': [{'createdAt': at, 'lines': lines}]};

Json synthetic() => {
  'settings': <String, dynamic>{},
  'localMenu': [
    {'id': 1, 'name': 'Falafel Dürüm', 'category': 'wrap', 'price': 140, 'active': true},
    {'id': 2, 'name': 'Ayran', 'category': 'drink', 'price': 40, 'active': true},
    {'id': 3, 'name': 'Humus', 'category': 'meze', 'price': 100, 'active': true},
    {'id': 4, 'name': 'Eski Tatlı', 'category': 'dessert', 'price': 90, 'active': false},
  ],
  'internalMenu': <Json>[],
  'orders': [
    order(1, 'Masa', '2026-12-22T09:00:00Z', [line(1, 'Falafel Dürüm', 140, 2), line(3, 'Humus', 50, 1, note: 'Yarım porsiyon')]),
    order(2, 'Gel-Al', '2026-12-21T09:00:00Z', [line(-5, 'Menü', 150, 1, components: [
      {'productId': 1, 'name': 'Falafel Dürüm', 'price': 140, 'qty': 1}, {'productId': 2, 'name': 'Ayran', 'price': 40, 'qty': 1}])]),
    order(3, 'Masa', '2026-12-22T10:00:00Z', [line(3, 'Humus', 100, 9)], cancelled: true),
    order(4, 'Masa', '2026-12-22T10:00:00Z', [line(3, 'Humus', 100, 9, voided: true)]),
  ],
  'manualDailyPlatformSales': [
    {'source': 'Yemeksepeti', 'day': '2026-12-22', 'importedOrders': [
      {'id': 'a', 'time': '12:30', 'grossCents': 30000, 'status': 'delivered', 'reportDetails': {'products': '1 x Falafel Dürüm + Ayran Menü, 1 x humus'}},
      {'id': 'b', 'time': '12:40', 'grossCents': 9900, 'status': 'cancelled', 'reportDetails': {'products': '3 x Humus'}},
    ]},
  ],
};

void main() {
  test('platform text becomes products; an option is not a product', () {
    expect(parsePlatformProducts('2 x Falafel Dürüm (Acılı, Büyük), 1 x Ayran'), [(name: 'Falafel Dürüm', qty: 2), (name: 'Ayran', qty: 1)]);
    expect(parsePlatformProducts('Humus x 3'), [(name: 'Humus', qty: 3)]);
    expect(parsePlatformProducts('Humus, Ayran'), [(name: 'Humus', qty: 1), (name: 'Ayran', qty: 1)]);
    expect(parsePlatformProducts(''), isEmpty);
    expect(foldName(' FALAFEL  Dürüm İçi '), 'falafel durum ici');
  });

  test('links: same name by itself, a combo is suggested and counted per part, sums stay whole', () {
    final s = synthetic(), before = copyJson(s);
    var names = platformNames(s);
    expect([for (final n in names) if (n.link == null) n.name], ['Falafel Dürüm + Ayran Menü']);
    expect(names.firstWhere((n) => n.name == 'humus').link!.parts, {3: 1});
    final guess = ProductLinks(s).suggest('Falafel Dürüm + Ayran Menü');
    expect(guess, {1: 1, 2: 1});
    var totals = productTotals(s, from: '2026-12-22', to: '2026-12-22');
    expect(totals.where((t) => !t.linked).single.qty, 1);
    expect(totals.fold<int>(0, (n, t) => n + t.cents), 28000 + 5000 + 30000);

    saveProductLink(s, 'Yemeksepeti', 'Falafel Dürüm + Ayran Menü', ProductLink(guess));
    names = platformNames(s);
    expect(names.where((n) => n.link == null), isEmpty);
    totals = productTotals(s, from: '2026-12-22', to: '2026-12-22');
    ProductTotal of(int id) => totals.firstWhere((t) => t.productId == id);
    expect(of(1).qty, 3);
    expect(of(1).byChannel, {'Masa': 2, 'Yemeksepeti': 1});
    expect((of(2).qty, of(3).qty), (1, 2));
    expect(totals.fold<int>(0, (n, t) => n + t.cents), 28000 + 5000 + 30000);
    expect(productTotals(s, channel: 'Gel-Al').map((t) => t.productId).toSet(), {1, 2});

    saveProductLink(s, 'Yemeksepeti', 'Falafel Dürüm + Ayran Menü', const ProductLink({}, ignored: true));
    expect(productTotals(s, channel: 'Yemeksepeti').map((t) => t.productId), [3]);
    // Orders and platform facts are never touched.
    expect(s['orders'], before['orders']);
    expect(s['manualDailyPlatformSales'], before['manualDailyPlatformSales']);
  });

  test('weak products: what sold least first, off-sale ones left out', () {
    final rows = weakProducts(synthetic(), from: '2026-12-22', to: '2026-12-22');
    expect(rows.first.product['name'], 'Ayran');
    expect((rows.first.qty, rows.first.last), (0, DateTime.utc(2026, 12, 21, 9)));
    expect(rows.any((r) => r.product['id'] == 4), isFalse);
  });

  test('stock: from the last count, minus dishes, half portions and waste', () {
    final s = synthetic();
    final chickpea = saveStockItem(s, name: 'Nohut', unit: 'g', warnAt: 1000);
    expect(() => saveStockItem(s, name: ' nohut', unit: 'g', warnAt: 0), throwsFormatException);
    saveRecipe(s, 1, {chickpea: 200});
    saveRecipe(s, 3, {chickpea: 100});
    expect(stockItems(s, now: now).single.counted, isFalse);
    expect(lowStock(s, now: now), isEmpty);
    addStockMove(s, item: chickpea, kind: 'count', qty: 2000, at: DateTime.utc(2026, 12, 22, 8));
    // 2 Dürüm + half a Humus at the table, one Humus on Yemeksepeti; the combo has no link yet.
    expect(stockItems(s, now: now).single.left, 2000 - 400 - 50 - 100);
    addStockMove(s, item: chickpea, kind: 'waste', qty: 500, at: DateTime.utc(2026, 12, 22, 11));
    expect(lowStock(s, now: now).single.left, 950);
    addStockMove(s, item: chickpea, kind: 'buy', qty: 5000, at: DateTime.utc(2026, 12, 22, 11, 30));
    expect(lowStock(s, now: now), isEmpty);
    expect(() => addStockMove(s, item: chickpea, kind: 'buy', qty: 0), throwsFormatException);
    expect(() => saveStockItem(s, id: chickpea, name: 'Nohut', unit: 'adet', warnAt: 0), throwsFormatException);
    removeStockItem(s, chickpea);
    expect(stockItems(s, now: now), isEmpty);
    expect((parseStockAmount('1,5 kg', 'g'), parseStockAmount('2 L', 'ml'), parseStockAmount('2 L', 'g'), parseStockAmount('x', 'g')), (1500, 2000, null, null));
    expect((stockAmount(1500, 'g'), stockAmount(12, 'adet')), ('1,5 kg', '12 adet'));
  });

  test('sold out today: refused in every order, campaigns too, back tomorrow', () {
    final s = synthetic();
    setSoldOutToday(s, 1, true);
    final out = soldOutToday(s);
    expect(out, {1});
    expect(isSoldOut(out, {'id': -5, 'components': [{'productId': 1}]}), isTrue);
    expect(() => validateVisibleProductLines(s, [line(1, 'Falafel Dürüm', 140, 1)]),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('bugün tükendi'))));
    validateVisibleProductLines(s, [line(2, 'Ayran', 40, 1)]);
    expect(soldOutToday(s, now: DateTime.now().add(const Duration(days: 1))), isEmpty);
    setSoldOutToday(s, 1, false);
    validateVisibleProductLines(s, [line(1, 'Falafel Dürüm', 140, 1)]);
  });

  test('bulk price: percent, amount, rounding, never below zero', () {
    expect(bulkPriceCents(14000, percent: 10, step: 500), 15500);
    expect(bulkPriceCents(14000, percent: 10), 15400);
    expect(bulkPriceCents(14000, percent: -10, step: 100), 12600);
    expect(bulkPriceCents(4000, amount: 1000), 5000);
    expect(bulkPriceCents(4000, amount: -5000), 0);
  });

  test('daily tasks: who and when, past days stay when a task goes', () {
    final s = synthetic();
    final id = addDailyTask(s, 'open', 'Işıkları aç');
    addDailyTask(s, 'close', 'Çöpü at');
    expect(() => addDailyTask(s, 'open', 'IŞIKLARI AÇ'), throwsFormatException);
    expect(() => addDailyTask(s, 'open', '  '), throwsFormatException);
    markDailyTask(s, '2026-12-22', id, 'Test Personel', now: now);
    expect(tasksDone(s, '2026-12-22')[id]!.staff, 'Test Personel');
    expect(tasksDone(s, '2026-12-23'), isEmpty);
    removeDailyTask(s, id);
    expect(dailyTaskList(s, 'open'), isEmpty);
    expect(tasksDone(s, '2026-12-22').length, 1);
    markDailyTask(s, '2026-12-22', id, null);
    expect(tasksDone(s, '2026-12-22'), isEmpty);
  });

  test('market price line: one point a day, every change, old alerts first', () {
    final s = <String, dynamic>{'marketPrices': <String, dynamic>{
      'tracked': [{'key': 'k', 'priceCents': 1200, 'lastCheckedAt': '2026-12-20T10:00:00Z'}],
      'priceAlerts': [{'id': 'x', 'key': 'k', 'oldPriceCents': 1000, 'newPriceCents': 1200, 'createdAt': '2026-12-10T10:00:00Z'}]}};
    expect([for (final p in marketPriceHistory(s, 'k')) p.cents], [1000, 1200, 1200]);
    keepMarketPrice(s, 'k', 1200, '2026-12-21T08:00:00Z');
    keepMarketPrice(s, 'k', 1200, '2026-12-21T14:00:00Z');
    keepMarketPrice(s, 'k', 1300, '2026-12-21T18:00:00Z');
    expect((s['marketPrices']['priceHistory']['k'] as List).length, 2);
    expect(marketPriceHistory(s, 'k').last.cents, 1300);
    expect(marketPriceHistory(s, 'k').first.cents, 1200);
  });
}
