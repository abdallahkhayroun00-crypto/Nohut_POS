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
    this.unknown = const [], this.unlinked = 0, this.before = const [], this.lastWeek = const []});
  final String day;
  final int falafel, wraps, onlineFalafel, onlineWraps;
  /// Falafel dishes sold today whose number is not known.
  final List<String> unknown;
  /// Online products sold today that wait for their menu product.
  final int unlinked;
  /// Yesterday and a week ago: (minute of the day, falafel, dürüm).
  final List<(int, int, int)> before, lastWeek;

  static ({int falafel, int wraps}) _until(List<(int, int, int)> of, int minute) => (
    falafel: of.where((b) => b.$1 < minute).fold(0, (n, b) => n + b.$2),
    wraps: of.where((b) => b.$1 < minute).fold(0, (n, b) => n + b.$3));

  /// Yesterday until [minute], for "Dün %".
  ({int falafel, int wraps}) yesterday(int minute) => _until(before, minute);
  /// The same weekday of last week until [minute], for "Geçen hafta %".
  ({int falafel, int wraps}) weekAgo(int minute) => _until(lastWeek, minute);

  Map<String, Object?> toJson() => {'day': day, 'falafel': falafel, 'wraps': wraps, 'onlineFalafel': onlineFalafel,
    'onlineWraps': onlineWraps, 'unknown': unknown, 'unlinked': unlinked, 'before': [for (final b in before) [b.$1, b.$2, b.$3]],
    'lastWeek': [for (final b in lastWeek) [b.$1, b.$2, b.$3]]};

  static KitchenDay? parse(Object? raw) {
    if (raw is! Map || raw['day'] is! String) return null;
    int i(Object? v) => v is int ? v : 0;
    List<(int, int, int)> times(Object? v) => [if (v is List) for (final b in v) if (b is List && b.length == 3) (i(b[0]), i(b[1]), i(b[2]))];
    return KitchenDay(day: raw['day'] as String, falafel: i(raw['falafel']), wraps: i(raw['wraps']),
      onlineFalafel: i(raw['onlineFalafel']), onlineWraps: i(raw['onlineWraps']), unlinked: i(raw['unlinked']),
      unknown: [if (raw['unknown'] is List) for (final n in raw['unknown'] as List) '$n'],
      before: times(raw['before']), lastWeek: times(raw['lastWeek']));
  }
}
