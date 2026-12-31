/// How many falafel one dish holds (owner 2026-12-22 and 2026-12-24).
library;

/// By product id, where the menu text has no number. The six of Falafel
/// Salatası (29) are round ones and count like the others.
const falafelPerDish = {0: 4, 51: 4, 2: 4, 3: 3, 4: 3, 55: 5, 29: 6};
final _written = RegExp(r'(\d+)\s*(?:adet\s+)?(?:çıtır\s+)?falafel', caseSensitive: false);

/// The number in the menu text ("6 adet falafel, humus, …") or in the name
/// ("1 Adet Falafel") wins. Null: a falafel dish without a known number;
/// 0: no falafel in it.
int? falafelIn({Object? id, String name = '', String text = ''}) {
  final n = int.tryParse((_written.firstMatch(text) ?? _written.firstMatch(name))?[1] ?? '') ?? falafelPerDish[id];
  if (n != null) return n;
  return '$name $text'.toLowerCase().contains('falafel') ? null : 0;
}

/// Falafel and dürüm of one day, and how far yesterday and the same weekday of
/// last week were at each minute.
class KitchenDay {
  const KitchenDay({required this.day, this.falafel = 0, this.wraps = 0, this.onlineFalafel = 0, this.onlineWraps = 0,
    this.dishes, this.unknown = const [], this.unlinked = 0, this.before = const [], this.lastWeek = const [], this.history = const {}});
  final String day;
  final int falafel, wraps, onlineFalafel, onlineWraps;
  /// Null when the Windows POS predates the additional counters.
  final KitchenDishDay? dishes;
  /// Falafel dishes sold today whose number is not known.
  final List<String> unknown;
  /// Online products sold today that wait for their menu product.
  final int unlinked;
  /// Yesterday and a week ago: (minute of the day, falafel, dürüm).
  final List<(int, int, int)> before, lastWeek;
  /// Whole days before [day], by date: falafel, dürüm, and the online part.
  final Map<String, (int, int, int, int)> history;

  /// How far back the card goes; [history] holds one more week to compare.
  static const daysBack = 7;

  static String shift(String day, int by) =>
      DateTime.parse('${day}T00:00:00Z').add(Duration(days: by)).toIso8601String().substring(0, 10);

  /// One whole day; online is null when Nohut POS did not send it. An older
  /// Nohut POS sends only yesterday and the same weekday of last week.
  ({int falafel, int wraps, int? onlineFalafel, int? onlineWraps})? on(String date) {
    if (date == day) return (falafel: falafel, wraps: wraps, onlineFalafel: onlineFalafel, onlineWraps: onlineWraps);
    if (history[date] case (final f, final w, final of, final ow)) return (falafel: f, wraps: w, onlineFalafel: of, onlineWraps: ow);
    final old = history.isNotEmpty ? null : date == shift(day, -1) ? before : date == shift(day, -7) ? lastWeek : null;
    if (old == null || old.isEmpty) return null;
    final all = _until(old, 1440);
    return (falafel: all.falafel, wraps: all.wraps, onlineFalafel: null, onlineWraps: null);
  }

  static ({int falafel, int wraps}) _until(List<(int, int, int)> of, int minute) => (
    falafel: of.where((b) => b.$1 < minute).fold(0, (n, b) => n + b.$2),
    wraps: of.where((b) => b.$1 < minute).fold(0, (n, b) => n + b.$3));

  /// Yesterday until [minute], for "Dün %".
  ({int falafel, int wraps}) yesterday(int minute) => _until(before, minute);
  /// The same weekday of last week until [minute], for "Geçen hafta %".
  ({int falafel, int wraps}) weekAgo(int minute) => _until(lastWeek, minute);

  Map<String, Object?> toJson() => {'day': day, 'falafel': falafel, 'wraps': wraps, 'onlineFalafel': onlineFalafel,
    'onlineWraps': onlineWraps, 'unknown': unknown, 'unlinked': unlinked, 'before': [for (final b in before) [b.$1, b.$2, b.$3]],
    'lastWeek': [for (final b in lastWeek) [b.$1, b.$2, b.$3]],
    if (dishes != null) 'dishes': dishes!.toJson(),
    if (history.isNotEmpty) 'history': {for (final MapEntry(:key, value: v) in history.entries) key: [v.$1, v.$2, v.$3, v.$4]}};

  static KitchenDay? parse(Object? raw) {
    if (raw is! Map || raw['day'] is! String) return null;
    int i(Object? v) => v is int ? v : 0;
    List<(int, int, int)> times(Object? v) => [if (v is List) for (final b in v) if (b is List && b.length == 3) (i(b[0]), i(b[1]), i(b[2]))];
    return KitchenDay(day: raw['day'] as String, dishes: KitchenDishDay.parse(raw['day'] as String, raw['dishes']), falafel: i(raw['falafel']), wraps: i(raw['wraps']),
      onlineFalafel: i(raw['onlineFalafel']), onlineWraps: i(raw['onlineWraps']), unlinked: i(raw['unlinked']),
      unknown: [if (raw['unknown'] is List) for (final n in raw['unknown'] as List) '$n'],
      before: times(raw['before']), lastWeek: times(raw['lastWeek']), history: {
        if (raw['history'] is Map) for (final MapEntry(:key, value: v) in (raw['history'] as Map).entries)
          if (v is List && v.length == 4 && DateTime.tryParse('$key') != null) '$key': (i(v[0]), i(v[1]), i(v[2]), i(v[3]))});
  }
}

typedef DishTotals = ({int portions, int fatte, int onlinePortions, int onlineFatte});
typedef DishPair = ({int portions, int fatte});

/// Additional prepared dish counts, kept separate from the v1 falafel/wrap
/// wire arrays so older phones keep their history and comparison behavior.
class KitchenDishDay {
  const KitchenDishDay({required this.day, required this.totals,
    this.before = const [], this.lastWeek = const [], this.history = const {}});
  final String day;
  final DishTotals totals;
  final List<(int, int, int)> before, lastWeek;
  final Map<String, DishTotals> history;

  DishTotals? on(String date) => date == day ? totals : history[date];

  static DishPair _until(List<(int, int, int)> rows, int minute) => (
    portions: rows.where((b) => b.$1 < minute).fold(0, (n, b) => n + b.$2),
    fatte: rows.where((b) => b.$1 < minute).fold(0, (n, b) => n + b.$3));
  DishPair yesterday(int minute) => _until(before, minute);
  DishPair weekAgo(int minute) => _until(lastWeek, minute);

  static List<int> _values(DishTotals n) =>
    [n.portions, n.fatte, n.onlinePortions, n.onlineFatte];

  Map<String, Object?> toJson() => {
    'totals': _values(totals),
    'before': [for (final b in before) [b.$1, b.$2, b.$3]],
    'lastWeek': [for (final b in lastWeek) [b.$1, b.$2, b.$3]],
    'history': {for (final e in history.entries) e.key: _values(e.value)},
  };

  static KitchenDishDay? parse(String day, Object? raw) {
    if (raw is! Map) return null;
    DishTotals? counts(Object? v) {
      if (v is! List || v.length != 4 || v.any((n) => n is! int || n < 0)) return null;
      return (portions: v[0] as int, fatte: v[1] as int,
        onlinePortions: v[2] as int, onlineFatte: v[3] as int);
    }
    List<(int, int, int)> times(Object? v) => [
      if (v is List) for (final b in v)
        if (b is List && b.length == 3 && b.every((n) => n is int && n >= 0))
          (b[0] as int, b[1] as int, b[2] as int)];
    final totals = counts(raw['totals']);
    if (totals == null) return null;
    final history = <String, DishTotals>{};
    if (raw['history'] is Map) {
      for (final e in (raw['history'] as Map).entries) {
        final n = counts(e.value);
        if (e.key is String && DateTime.tryParse(e.key as String) != null && n != null) {
          history[e.key as String] = n;
        }
      }
    }
    return KitchenDishDay(day: day, totals: totals, before: times(raw['before']),
      lastWeek: times(raw['lastWeek']), history: history);
  }
}
