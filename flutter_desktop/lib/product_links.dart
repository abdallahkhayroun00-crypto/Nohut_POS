/// Which POS product is a name on Trendyol Go, Yemeksepeti or Migros Yemek
/// (owner 2026-12-22), so best sellers count every channel. The same name is
/// linked by itself; any other name is suggested and confirmed once by the
/// owner. Platform names, prices and orders are never changed.
library;

import 'package:nohut_core/dish_options.dart' show halfPortion;

import 'order_reporting.dart' show istanbulDay;
import 'pos_logic.dart';
import 'trendyol_go_readonly.dart' show tgoCountsAsSale, tgoOrders;

const saleChannels = ['Masa', 'Gel-Al', 'Trendyol Go', 'Yemeksepeti', 'Migros Yemek'];
const _online = {'Trendyol Go', 'Yemeksepeti', 'Migros Yemek'};

/// Lower case, no Turkish marks, single spaces: "Falafel DÜRÜM " = "falafel durum".
String foldName(String text) {
  const map = {'ı': 'i', 'İ': 'i', 'I': 'i', 'ş': 's', 'Ş': 's', 'ğ': 'g', 'Ğ': 'g', 'ü': 'u', 'Ü': 'u',
    'ö': 'o', 'Ö': 'o', 'ç': 'c', 'Ç': 'c', 'â': 'a', 'î': 'i', 'û': 'u'};
  final b = StringBuffer();
  for (final ch in text.split('')) {
    b.write(map[ch] ?? ch.toLowerCase());
  }
  return b.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// "2 x Falafel Dürüm (Acılı, Büyük), 1 x Ayran" → products with quantity.
/// A comma inside brackets, or a part without a number after a counted
/// product, is an option of that product.
List<({String name, int qty})> parsePlatformProducts(String text) {
  final parts = <String>[];
  var depth = 0, start = 0;
  for (var i = 0; i <= text.length; i++) {
    final ch = i == text.length ? '\n' : text[i];
    if (ch == '(' || ch == '[') depth++;
    if ((ch == ')' || ch == ']') && depth > 0) depth--;
    if (i == text.length || depth == 0 && const {',', ';', '\n', '|'}.contains(ch)) {
      parts.add(text.substring(start, i).trim());
      start = i + 1;
    }
  }
  final counted = RegExp(r'^(\d{1,3})\s*(?:[xX×*]|adet\b)?\s*(\D.*)$');
  final tail = RegExp(r'^(.*\D)\s*[xX×]\s*(\d{1,3})$');
  final out = <({String name, int qty})>[];
  final anyCounted = parts.any(counted.hasMatch);
  for (final part in parts) {
    if (part.isEmpty) continue;
    final m = counted.firstMatch(part), t = tail.firstMatch(part);
    var name = part, qty = 1;
    if (m != null) {
      qty = int.parse(m[1]!); name = m[2]!;
    } else if (t != null) {
      name = t[1]!; qty = int.parse(t[2]!);
    } else if (anyCounted && out.isNotEmpty) {
      continue;
    }
    name = name.replaceAll(RegExp(r'\s*[\(\[].*$'), '').trim();
    if (name.isEmpty || qty < 1) continue;
    out.add((name: name, qty: qty));
  }
  return out;
}

/// One product line as it was sold. [cents] is the paid line amount; for the
/// CSV platforms only the order total is known, so it is shared out later.
class SoldLine {
  const SoldLine({required this.channel, required this.at, required this.name, required this.qty,
    this.cents, this.productId, this.orderCents, this.orderKey, this.half = false});
  final String channel, name;
  final DateTime at;
  final int qty;
  final int? cents, productId, orderCents;
  final String? orderKey;
  /// "Yarım porsiyon": one sale, half of the ingredients.
  final bool half;
}

DateTime? _importedAt(Object? day, Object? time) {
  final t = RegExp(r'^\d{2}:\d{2}').firstMatch('${time ?? ''}')?[0] ?? '12:00';
  return DateTime.tryParse('${day}T$t:00+03:00')?.toUtc();
}

/// Every sold product line of every channel. Cancelled and test orders never
/// count, a Trendyol order counts once it is delivered, or with [made] as soon
/// as the kitchen has it.
Iterable<SoldLine> soldLines(Json state, {bool made = false}) sync* {
  for (final o in asMaps(state['orders'])) {
    if (o['cancelled'] == true || o['demoRemoteStatus'] != null ||
        !const {'Masa', 'Gel-Al'}.contains(o['source'])) continue;
    for (final b in asMaps(o['batches'])) {
      final at = DateTime.tryParse('${b['createdAt'] ?? o['createdAt']}')?.toUtc();
      if (at == null) continue;
      for (final l in asMaps(b['lines'])) {
        if (l['voided'] == true || l['correction'] == true) continue;
        final qty = (l['qty'] as num?)?.toInt() ?? 0;
        if (qty < 1) continue;
        final parts = asMaps(l['components']), total = cents(l['price']) * qty;
        if (parts.isEmpty) {
          yield SoldLine(channel: '${o['source']}', at: at, name: '${l['name'] ?? l['productKey']}', qty: qty,
            cents: total, half: '${l['note'] ?? ''}'.contains(halfPortion), productId: l['customItem'] == true ? null : l['productId'] as int?);
          continue;
        }
        // A campaign: each product inside it was sold, the price is shared.
        final split = shareCents(total, [for (final c in parts) cents(c['price'])]);
        for (final (i, c) in parts.indexed) {
          yield SoldLine(channel: '${o['source']}', at: at, name: '${c['name']}',
            qty: qty * ((c['qty'] as num?)?.toInt() ?? 1), cents: split[i], productId: c['productId'] as int?);
        }
      }
    }
  }
  for (final o in tgoOrders(state)) {
    if (made ? o['testPackage'] == true || !const {'Picking', 'Invoiced', 'Shipped', 'Delivered'}.contains(o['status']) : !tgoCountsAsSale(o)) continue;
    final at = DateTime.tryParse('${o['createdAt']}')?.toUtc();
    if (at == null) continue;
    for (final l in asMaps(o['lines'])) {
      final qty = (l['qty'] as num?)?.toInt() ?? 0, unit = l['unitPriceCents'];
      if (qty < 1 || '${l['name'] ?? ''}'.trim().isEmpty) continue;
      yield SoldLine(channel: 'Trendyol Go', at: at, name: '${l['name']}'.trim(), qty: qty,
        cents: unit is int ? unit * qty : 0);
    }
  }
  for (final d in asMaps(state['manualDailyPlatformSales'])) {
    if (d['voided'] == true || !_online.contains(d['source'])) continue;
    for (final o in asMaps(d['importedOrders'])) {
      if (o['status'] != 'delivered') continue;
      final details = o['reportDetails'], at = _importedAt(d['day'], o['time']);
      final text = details is Map ? details['products'] : null;
      if (text is! String || at == null) continue;
      for (final p in parsePlatformProducts(text)) {
        yield SoldLine(channel: '${d['source']}', at: at, name: p.name, qty: p.qty,
          orderCents: o['grossCents'] is int ? o['grossCents'] as int : 0, orderKey: '${d['source']}|${o['id']}');
      }
    }
  }
}

/// [total] split by [weights], never losing a kuruş.
List<int> shareCents(int total, List<int> weights) {
  if (weights.isEmpty) return const [];
  final sum = weights.fold<int>(0, (a, b) => a + b);
  final out = <int>[];
  var used = 0, seen = 0;
  for (final w in weights) {
    seen += sum == 0 ? 1 : w;
    final until = total * seen ~/ (sum == 0 ? weights.length : sum);
    out.add(until - used);
    used = until;
  }
  return out;
}

/// The owner's answer for one platform name.
class ProductLink {
  const ProductLink(this.parts, {this.ignored = false});
  /// Product id → how many of it one platform product holds.
  final Map<int, int> parts;
  final bool ignored;

  static ProductLink? parse(Object? raw) {
    if (raw is! Map) return null;
    if (raw['ignored'] == true) return const ProductLink({}, ignored: true);
    final parts = {for (final p in asMaps(raw['parts'])) if (p['id'] is int && p['qty'] is int) p['id'] as int: p['qty'] as int};
    return parts.isEmpty ? null : ProductLink(parts);
  }

  Json toJson() => ignored ? {'ignored': true} : {'parts': [for (final e in parts.entries) {'id': e.key, 'qty': e.value}]};
}

String linkKey(String platform, String name) => '$platform|${foldName(name)}';

void saveProductLink(Json state, String platform, String name, ProductLink? link) {
  final all = state.putIfAbsent('productLinks', () => <String, dynamic>{}) as Map;
  link == null ? all.remove(linkKey(platform, name)) : all[linkKey(platform, name)] = link.toJson();
}

class ProductLinks {
  ProductLinks(this.state) {
    for (final p in products) {
      byId[p['id'] as int] = p;
      for (final n in {'${p['name']}', if (p['displayName'] is Map) '${(p['displayName'] as Map)['tr'] ?? ''}'}) {
        final key = foldName(n);
        if (key.isNotEmpty) _byName.putIfAbsent(key, () => p['id'] as int);
      }
    }
  }
  final Json state;
  final byId = <int, Json>{};
  final _byName = <String, int>{};
  late final List<Json> products = [
    for (final p in [...asMaps(state['localMenu']), ...asMaps(state['internalMenu'])]) if (p['id'] is int && '${p['name'] ?? ''}'.isNotEmpty) p];

  String nameOf(int id) => '${byId[id]?['name'] ?? 'Ürün $id'}';

  /// The confirmed link, or the menu product of exactly the same name.
  ProductLink? of(String platform, String name) {
    final saved = state['productLinks'];
    final own = saved is Map ? ProductLink.parse(saved[linkKey(platform, name)]) : null;
    if (own != null) return own;
    final same = _byName[foldName(name)];
    return same == null ? null : ProductLink({same: 1});
  }

  bool confirmed(String platform, String name) =>
      state['productLinks'] is Map && (state['productLinks'] as Map).containsKey(linkKey(platform, name));

  static const _weak = {'ve', 'ile', 'menu', 'menusu', 'adet', 'gr', 'ml', 'cl', 'lt', 'porsiyon', 'yemek'};
  Set<String> _words(String text) =>
      {for (final w in foldName(text).split(' ')) if (w.isNotEmpty && !_weak.contains(w) && !RegExp(r'^\d+$').hasMatch(w)) w};

  int? _closest(String name) {
    final same = _byName[foldName(name)];
    if (same != null) return same;
    final want = _words(name);
    if (want.isEmpty) return null;
    int? best;
    var score = 0.0;
    for (final p in products) {
      if (p['active'] == false) continue;
      final has = _words('${p['name']}');
      if (has.isEmpty) continue;
      final hit = want.intersection(has).length;
      final s = 2 * hit / (want.length + has.length);
      if (s > score) { score = s; best = p['id'] as int; }
    }
    return score >= .5 ? best : null;
  }

  /// A guess for the owner to confirm; "Dürüm + Ayran" is guessed per part.
  Map<int, int> suggest(String name) {
    final whole = _closest(name);
    final pieces = name.split(RegExp(r'\s*(?:\+|&|\bve\b|\bile\b)\s*', caseSensitive: false))
        .where((p) => p.trim().isNotEmpty).toList();
    if (pieces.length > 1) {
      final out = <int, int>{};
      for (final piece in pieces) {
        final m = RegExp(r'^(\d{1,2})\s*(?:[xX×]|adet)?\s+(.+)$').firstMatch(piece.trim());
        final id = _closest(m == null ? piece : m[2]!);
        if (id == null) return whole == null ? const {} : {whole: 1};
        out[id] = (out[id] ?? 0) + (m == null ? 1 : int.parse(m[1]!));
      }
      return out;
    }
    return whole == null ? const {} : {whole: 1};
  }
}

/// A platform name with how often it was sold.
typedef PlatformName = ({String platform, String name, int qty, ProductLink? link, bool confirmed});

List<PlatformName> platformNames(Json state, {ProductLinks? links}) {
  final l = links ?? ProductLinks(state);
  final names = <String, (String, String, int)>{};
  for (final s in soldLines(state)) {
    if (!_online.contains(s.channel)) continue;
    final key = linkKey(s.channel, s.name), old = names[key];
    names[key] = (s.channel, old?.$2 ?? s.name, (old?.$3 ?? 0) + s.qty);
  }
  return [
    for (final (platform, name, qty) in names.values)
      (platform: platform, name: name, qty: qty, link: l.of(platform, name), confirmed: l.confirmed(platform, name)),
  ]..sort((a, b) => (a.link == null) != (b.link == null) ? (a.link == null ? -1 : 1)
      : b.qty != a.qty ? b.qty.compareTo(a.qty) : a.name.compareTo(b.name));
}

class ProductTotal {
  ProductTotal(this.key, this.name, {this.productId, this.linked = true});
  final String key, name;
  final int? productId;
  /// False: a platform name that waits for its link.
  final bool linked;
  int qty = 0, cents = 0;
  final byChannel = <String, int>{};
  DateTime? last;
}

/// One counted POS product with its time, for best sellers and stock.
Iterable<({SoldLine line, int? productId, int qty, int cents, bool linked})> countedProducts(Json state,
    {ProductLinks? links, bool made = false, Set<String>? days}) sync* {
  final l = links ?? ProductLinks(state);
  final lines = [for (final s in soldLines(state, made: made)) if (days == null || days.contains(istanbulDay(s.at))) s];
  // CSV orders: the order total is shared by the POS prices of what was in it.
  final orders = <String, List<SoldLine>>{};
  for (final s in lines) {
    if (s.orderKey != null) (orders[s.orderKey!] ??= []).add(s);
  }
  int price(int id) => cents(l.byId[id]?['price'] is num ? l.byId[id]!['price'] : 0);
  int weight(SoldLine s) {
    final link = l.of(s.channel, s.name);
    if (link == null || link.ignored) return 0;
    return s.qty * link.parts.entries.fold<int>(0, (n, e) => n + price(e.key) * e.value);
  }
  final share = <SoldLine, int>{};
  for (final group in orders.values) {
    // A name without a link gets an average product's share, not nothing.
    final known = [for (final s in group) if (weight(s) > 0) weight(s) ~/ s.qty];
    final average = known.isEmpty ? 1 : known.fold<int>(0, (a, b) => a + b) ~/ known.length;
    final parts = shareCents(group.first.orderCents ?? 0, [for (final s in group)
      l.of(s.channel, s.name) == null ? average * s.qty : weight(s)]);
    for (final (i, s) in group.indexed) {
      share[s] = parts[i];
    }
  }
  for (final s in lines) {
    final amount = s.cents ?? share[s] ?? 0;
    if (!_online.contains(s.channel)) {
      yield (line: s, productId: s.productId != null && l.byId.containsKey(s.productId) ? s.productId : l._byName[foldName(s.name)],
        qty: s.qty, cents: amount, linked: true);
      continue;
    }
    final link = l.of(s.channel, s.name);
    if (link == null) { yield (line: s, productId: null, qty: s.qty, cents: amount, linked: false); continue; }
    if (link.ignored) continue;
    final parts = link.parts.entries.toList();
    final split = shareCents(amount, [for (final p in parts) price(p.key) * p.value]);
    for (final (i, p) in parts.indexed) {
      yield (line: s, productId: p.key, qty: s.qty * p.value, cents: split[i], linked: true);
    }
  }
}

/// Totals per product between two Istanbul days (both included).
List<ProductTotal> productTotals(Json state, {String? from, String? to, String? channel, bool byMoney = false, ProductLinks? links}) {
  final l = links ?? ProductLinks(state);
  final totals = <String, ProductTotal>{};
  for (final p in countedProducts(state, links: l)) {
    if (channel != null && p.line.channel != channel) continue;
    final day = istanbulDay(p.line.at);
    if (from != null && day.compareTo(from) < 0 || to != null && day.compareTo(to) > 0) continue;
    final id = p.productId;
    final key = id != null ? '$id' : '${p.linked ? '' : '${p.line.channel}|'}${foldName(p.line.name)}';
    final t = totals[key] ??= ProductTotal(key, id != null ? l.nameOf(id) : p.line.name, productId: id, linked: p.linked);
    t.qty += p.qty;
    t.cents += p.cents;
    t.byChannel[p.line.channel] = (t.byChannel[p.line.channel] ?? 0) + p.qty;
    if (t.last == null || p.line.at.isAfter(t.last!)) t.last = p.line.at;
  }
  return totals.values.toList()..sort((a, b) {
    final first = byMoney ? b.cents.compareTo(a.cents) : b.qty.compareTo(a.qty);
    if (first != 0) return first;
    final second = byMoney ? b.qty.compareTo(a.qty) : b.cents.compareTo(a.cents);
    return second != 0 ? second : a.name.compareTo(b.name);
  });
}

/// Menu products on sale, the weakest first: never sold, then fewest sold.
/// [last] is the last sale ever, not only of the period.
List<({Json product, int qty, int cents, DateTime? last})> weakProducts(Json state, {String? from, String? to, ProductLinks? links}) {
  final l = links ?? ProductLinks(state);
  final sold = {for (final t in productTotals(state, from: from, to: to, links: l)) if (t.productId != null) t.productId!: t};
  final ever = {for (final t in productTotals(state, links: l)) if (t.productId != null) t.productId!: t.last};
  return [
    for (final p in l.products)
      if (p['active'] != false && p['price'] is num)
        (product: p, qty: sold[p['id']]?.qty ?? 0, cents: sold[p['id']]?.cents ?? 0, last: ever[p['id']]),
  ]..sort((a, b) {
    if (a.qty != b.qty) return a.qty.compareTo(b.qty);
    if (a.last == null || b.last == null) return a.last == b.last ? '${a.product['name']}'.compareTo('${b.product['name']}') : a.last == null ? -1 : 1;
    return a.last!.compareTo(b.last!);
  });
}
