import 'package:nohut_core/rating_trend.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 24, 12);
  Map<String, Object?> r(int daysAgo, int f, int s, int d) => {'createdAt': now.subtract(Duration(days: daysAgo)).toIso8601String(),
    'average': ((f + s + d) * 10 / 3).round(), 'flavor': f * 10, 'service': s * 10, 'delivery': d * 10};
  final rows = [r(1, 5, 5, 4), r(10, 3, 3, 3), r(40, 5, 5, 5), r(50, 4, 5, 5), r(200, 5, 5, 5)];

  test('exact stars and the change of 30 days', () {
    final t = RatingTrend.of(rows, now);
    expect(starText(t.now.stars), '4,47'); // 67 of 75 points
    expect(starText(t.before.stars), '4,89');
    expect(starText(t.change((s) => s.stars)), '-0,42');
    expect(starDirection(t.change((s) => s.stars)), -1);
    expect(starText(t.recent.stars), '3,83');
    expect(starText(t.previous!.stars), '4,83');
    expect(starText(t.now.deliveryStars), '4,40');
    expect(t.months.last.$1, '2026-12');
    expect(t.months.last.$2.n, 2);
  });

  test('totals of all reviews with only the newest rows', () {
    final all = RatingSums.all(rows), t = RatingTrend.of(rows.take(3), now, sums: RatingSums.parse(all.toJson()));
    expect(t.now.stars, all.stars);
    expect(starText(t.before.stars), '4,89');
    expect(t.previous, isNull, reason: 'the rows end 40 days ago');
    expect(t.months.map((m) => m.$1), ['2026-12']);
  });

  test('no reviews, no scores, a rating without its three parts', () {
    final none = RatingTrend.of(const [], now);
    expect((none.now.stars, none.change((s) => s.stars), starText(none.now.stars)), (null, null, '—'));
    final only = RatingSums.of({'average': 40});
    expect((only.stars, only.flavorStars), (4.0, null));
    expect(RatingSums.of({'comment': 'x'}).n, 0);
    expect(starDirection(.004), 0);
  });
}
