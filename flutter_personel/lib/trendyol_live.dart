/// Platform orders our server gets itself (Trendyol GO from its API, owner
/// 2026-12-21; Yemeksepeti and Migros from its inbox, once linked), laid over what Nohut POS last reported, so the phones are current while the
/// POS is closed. Display only: the POS keeps the books.
library;

import 'package:nohut_core/rating_trend.dart';

import 'cloud_link.dart' show CloudLink;

typedef Json = Map<String, dynamic>;

List<Json> _rows(Object? v) => [if (v is List) for (final r in v) if (r is Map) Map<String, dynamic>.from(r)];
int? _ms(Object? iso) => DateTime.tryParse('${iso ?? ''}')?.millisecondsSinceEpoch;
bool _cancelled(Json o) => const {'cancelled', 'unsupplied'}.contains('${o['status']}'.toLowerCase());

/// [mirror] = the POS's rows of [day] (yyyy-MM-dd, Istanbul). The same order is
/// recognised by its platform time and amount; it keeps the POS daily number
/// and gets the live status and items.
List<Json> mergeLiveOrders(List<Json> mirror, List<Json> live, String day, {bool keepCancelled = false}) {
  final left = [
    for (final o in live)
      if (_ms(o['createdAt']) case final int at
          when DateTime.fromMillisecondsSinceEpoch(at, isUtc: true)
                  .add(const Duration(hours: 3)).toIso8601String().substring(0, 10) == day)
        o,
  ];
  final out = <Json>[];
  for (final m in mirror) {
    final i = left.indexWhere((l) => l['source'] == m['source'] && _ms(l['createdAt']) == _ms(m['createdAt']) && l['totalCents'] == m['totalCents']);
    if (i < 0) {
      out.add(m);
      continue;
    }
    out.add({...m, ..._closed(left.removeAt(i))});
  }
  out.addAll(left.map(_closed));
  // Live rows (they have a packageId) and Trendyol: a cancelled one is no sale.
  if (!keepCancelled) out.removeWhere((o) => (o['source'] == 'Trendyol Go' || o['packageId'] != null) && _cancelled(o));
  out.sort((a, b) => (_ms(a['createdAt']) ?? 0).compareTo(_ms(b['createdAt']) ?? 0));
  return out;
}

Json _closed(Json o) => {...o, 'cancelled': _cancelled(o), 'closed': o['status'] == 'Delivered' || _cancelled(o)};

/// [pos] = the POS review page (all reviews, its numbers); [live] = the last
/// 30 days from Trendyol. Known rows get the live answer, new ones are counted.
Json mergeLiveReviews(Json? pos, List<Json> live, String? updatedAt) {
  final rows = _rows(pos?['reviews']);
  final at = {for (var i = 0; i < rows.length; i++) '${rows[i]['reviewId']}': i};
  final oldest = rows.isEmpty ? null : rows.map((r) => '${r['createdAt']}').reduce((a, b) => a.compareTo(b) < 0 ? a : b);
  // The POS page holds its newest 100: an older live row is already in its numbers.
  final full = rows.length >= 100;
  final dist = <String, int>{
    for (var i = 1; i <= 5; i++) '$i': ((pos?['distribution'] as Map?)?['$i'] as num?)?.toInt() ?? 0};
  var total = (pos?['total'] as num?)?.toInt() ?? 0;
  var waiting = (pos?['waiting'] as num?)?.toInt() ?? 0;
  var answered = (pos?['answered'] as num?)?.toInt() ?? 0;
  var unread = (pos?['unread'] as num?)?.toInt() ?? 0;
  var rated = dist.values.fold<int>(0, (a, b) => a + b);
  var sum = ((pos?['average10'] as num?) ?? 0) * rated;
  var sums = _sumsOf(pos) ?? const RatingSums();
  void count(Object? status, int by) {
    if (status == 'waiting') waiting += by;
    if (status == 'answered') answered += by;
  }
  for (final l in live) {
    final i = at['${l['reviewId']}'];
    if (i != null) {
      final old = rows[i];
      // A reply just sent from the POS can still read "waiting" on Trendyol.
      if (l['replyStatus'] == 'waiting' && old['replyStatus'] == 'pendingApproval') continue;
      count(old['replyStatus'], -1);
      count(l['replyStatus'], 1);
      rows[i] = {...old, 'replyStatus': l['replyStatus'], 'replyText': l['replyText']};
      continue;
    }
    if (full && '${l['createdAt']}'.compareTo(oldest!) < 0) continue;
    rows.add(l);
    total++;
    unread++;
    sums += RatingSums.of(l);
    count(l['replyStatus'], 1);
    if (l['average'] is num) {
      final v = (l['average'] as num).toInt();
      final star = '${((v + 5) ~/ 10).clamp(1, 5)}';
      dist[star] = dist[star]! + 1;
      rated++;
      sum += v;
    }
  }
  rows.sort((a, b) => '${b['createdAt']}'.compareTo('${a['createdAt']}'));
  return {
    ...?pos, 'ok': true, 'connected': true, 'empty': false, 'reviews': rows, 'total': total, 'waiting': waiting,
    'answered': answered, 'unread': unread, 'distribution': dist, 'sums': sums.toJson(),
    'average10': rated == 0 ? null : (sum / rated).round(), 'updatedAt': updatedAt ?? pos?['updatedAt'],
  };
}

/// An older Nohut POS sends no totals: its rounded average has to do.
RatingSums? _sumsOf(Json? page) {
  if (RatingSums.parse(page?['sums']) case final sums?) return sums;
  final rated = ((page?['distribution'] as Map?)?.values ?? const []).fold<int>(0, (n, v) => n + (v is num ? v.toInt() : 0));
  final average = page?['average10'];
  return rated == 0 || average is! num ? null : RatingSums(n: rated, overall: (average * 3).round() * rated);
}

/// Our stars from what [cloudPlatformReviews] returned.
RatingTrend? ratingTrendOf(Json? reviews, DateTime now) => reviews == null ? null
    : RatingTrend.of(_rows(reviews['reviews']), now, sums: _sumsOf(reviews));

String reviewPlatformName(Object? id) =>
    const {'trendyol_go': 'Trendyol Go', 'yemeksepeti': 'Yemeksepeti', 'migros_yemek': 'Migros Yemek'}[id] ?? '${id ?? ''}';

/// Geri Bildirimler from the cloud for Yönetici and Personel: the POS review
/// page with Trendyol's own last 30 days on top.
///
/// Yemeksepeti and Migros reviews heard by the restaurant phone are added, so
/// they are here while the POS is off too.
Future<Json> cloudPlatformReviews(CloudLink c) async {
  final heard = c.heardReviews();
  final base = await _posAndTrendyol(c);
  final rows = [for (final r in await heard) {...r, 'replyStatus': 'external'}];
  return rows.isEmpty ? base : mergeLiveReviews(base, rows, base['updatedAt'] as String?);
}

Future<Json> _posAndTrendyol(CloudLink c) async {
  final live = c.liveTrendyolReviews();
  final r = await c.read('nohut_owner_projection_view', {'p_kind': 'platform_reviews'});
  if (r['status'] == 'forbidden') throw const FormatException('Bu bölüm için yetkiniz yok.');
  final pos = r['status'] == 'ok' && r['payload'] is Map ? Map<String, dynamic>.from(r['payload'] as Map) : null;
  final now = await live;
  if (now != null && (pos != null || r['status'] == 'empty')) {
    return mergeLiveReviews(pos, _rows(now['reviews']), now['updatedAt'] as String?);
  }
  if (r['status'] == 'empty') return {'ok': true, 'connected': false, 'empty': true, 'reviews': const []};
  if (pos == null) throw const FormatException('Bulut verisi alınamadı.');
  return {...pos, 'ok': true, 'connected': true, 'canReply': r['canReply'] == true, 'updatedAt': r['updatedAt']};
}
