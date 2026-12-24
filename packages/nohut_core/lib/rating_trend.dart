/// Our stars: how much now, and how much up or down (owner 2026-12-24). One
/// rule for Nohut POS and the phones, counted from the reviews themselves; it
/// is not the platform's official figure.
library;

typedef _Row = Map<Object?, Object?>;

int? _int(Object? v) => v is num ? v.round() : null;

/// Sums of a set of reviews. Scores arrive in tenths of a star; the overall is
/// kept in thirtieths, so 5 + 5 + 4 is 4,67 and not the rounded 4,7.
class RatingSums {
  const RatingSums({this.n = 0, this.overall = 0, this.parts = 0, this.flavor = 0, this.service = 0, this.delivery = 0});
  /// [parts] = reviews that carry all three scores.
  final int n, overall, parts, flavor, service, delivery;

  /// One row: `average`, `flavor`, `service`, `delivery` in tenths.
  factory RatingSums.of(_Row r) {
    final a = _int(r['average']), f = _int(r['flavor']), s = _int(r['service']), d = _int(r['delivery']);
    if (f != null && s != null && d != null) return RatingSums(n: 1, overall: f + s + d, parts: 1, flavor: f, service: s, delivery: d);
    return a == null ? const RatingSums() : RatingSums(n: 1, overall: a * 3);
  }
  static RatingSums all(Iterable<_Row> rows) => rows.fold(const RatingSums(), (a, r) => a + RatingSums.of(r));

  static RatingSums? parse(Object? v) => v is Map && _int(v['n']) != null && _int(v['overall']) != null
      ? RatingSums(n: _int(v['n'])!, overall: _int(v['overall'])!, parts: _int(v['parts']) ?? 0,
          flavor: _int(v['flavor']) ?? 0, service: _int(v['service']) ?? 0, delivery: _int(v['delivery']) ?? 0)
      : null;
  Map<String, Object?> toJson() => {'n': n, 'overall': overall, 'parts': parts, 'flavor': flavor, 'service': service, 'delivery': delivery};

  RatingSums operator +(RatingSums o) => _with(o, 1);
  RatingSums operator -(RatingSums o) => _with(o, -1);
  RatingSums _with(RatingSums o, int by) => RatingSums(n: n + by * o.n, overall: overall + by * o.overall, parts: parts + by * o.parts,
      flavor: flavor + by * o.flavor, service: service + by * o.service, delivery: delivery + by * o.delivery);

  /// Stars, 0–5; null without a review.
  double? get stars => n <= 0 ? null : overall / (n * 30);
  double? get flavorStars => parts <= 0 ? null : flavor / (parts * 10);
  double? get serviceStars => parts <= 0 ? null : service / (parts * 10);
  double? get deliveryStars => parts <= 0 ? null : delivery / (parts * 10);
}

class RatingTrend {
  const RatingTrend({required this.now, required this.before, required this.recent, required this.previous, required this.months});
  /// Every review; the same as it stood [days] days ago; only the last [days]
  /// days; the [days] days before them (null = not all rows are here).
  final RatingSums now, before, recent;
  final RatingSums? previous;
  /// The last six months (yyyy-MM, Istanbul), oldest first.
  final List<(String, RatingSums)> months;
  static const days = 30;

  double? change(double? Function(RatingSums) of) {
    final a = of(now), b = of(before);
    return a == null || b == null ? null : a - b;
  }

  /// [sums] = totals of all reviews when [rows] holds only the newest ones.
  static RatingTrend of(Iterable<_Row> rows, DateTime at, {RatingSums? sums}) {
    final dated = [for (final r in rows) if (DateTime.tryParse('${r['createdAt']}')?.toUtc() case final DateTime t) (t, RatingSums.of(r))];
    final now = sums ?? RatingSums.all(rows), utc = at.toUtc();
    final cut = utc.subtract(const Duration(days: days)), cut2 = utc.subtract(const Duration(days: 2 * days));
    RatingSums span(bool Function(DateTime) keep) => dated.where((d) => keep(d.$1)).fold(const RatingSums(), (a, d) => a + d.$2);
    final recent = span((t) => t.isAfter(cut));
    final oldest = dated.isEmpty ? null : dated.map((d) => d.$1).reduce((a, b) => a.isBefore(b) ? a : b);
    bool covers(DateTime from) => dated.fold(0, (n, d) => n + d.$2.n) >= now.n || oldest != null && oldest.isBefore(from);
    String month(DateTime t) => t.add(const Duration(hours: 3)).toIso8601String().substring(0, 7);
    final local = utc.add(const Duration(hours: 3));
    return RatingTrend(
      now: now, before: covers(cut) ? now - recent : const RatingSums(), recent: recent,
      previous: covers(cut2) ? span((t) => t.isAfter(cut2) && !t.isAfter(cut)) : null,
      months: [for (var i = 5; i >= 0; i--)
        if (DateTime.utc(local.year, local.month - i) case final m when covers(m.subtract(const Duration(hours: 3))))
          (m.toIso8601String().substring(0, 7), span((t) => month(t) == m.toIso8601String().substring(0, 7)))],
    );
  }
}

/// "4,66"; one digit for a single review.
String starText(double? v, [int digits = 2]) => v == null ? '—' : v.toStringAsFixed(digits).replaceAll('.', ',');
/// −1, 0 or 1, as far as the two shown digits tell.
int starDirection(double? change) => change == null || change.abs() < .005 ? 0 : change > 0 ? 1 : -1;
