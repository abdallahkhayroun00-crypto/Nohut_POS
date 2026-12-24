import 'package:nohut_core/rating_trend.dart';

import 'pos_logic.dart';
import 'review_repository.dart';
import 'review_sync_service.dart' show reviewRowsStateKey;
import 'trendyol_go_readonly.dart' show tgoOrders;

/// Who wrote a review (owner 2026-12-24). Trendyol sends no name with a review,
/// only the order it belongs to, so the name comes from that order.
class ReviewCustomers {
  ReviewCustomers(Json state) {
    for (final o in tgoOrders(state)) {
      final name = '${o['customerName'] ?? ''}'.trim();
      if (name.isEmpty) continue;
      for (final id in {'${o['orderNumber'] ?? ''}', '${o['orderId'] ?? ''}'}) {
        if (id.isNotEmpty) _byNumber[id] = name;
      }
      if (DateTime.tryParse('${o['createdAt']}') case final DateTime at) (_byMinute[at.millisecondsSinceEpoch ~/ 60000] ??= []).add((at, o, name));
    }
  }
  final _byNumber = <String, String>{};
  final _byMinute = <int, List<(DateTime, Json, String)>>{};

  String? of(Json review) {
    final direct = _byNumber['${review['orderNumber'] ?? ''}'];
    if (direct != null) return direct;
    // Another kind of number: the one order given at that moment with the same
    // products. In doubt no name.
    final at = DateTime.tryParse('${review['orderCreatedAt'] ?? ''}');
    if (at == null) return null;
    final wanted = {for (final p in review['products'] as List? ?? const []) '$p'.trim()};
    final minute = at.millisecondsSinceEpoch ~/ 60000;
    final near = [for (var m = minute - 1; m <= minute + 1; m++) ...?_byMinute[m]]
        .where((o) => o.$1.difference(at).inSeconds.abs() <= 60 && asMaps(o.$2['lines']).any((l) => wanted.contains('${l['name']}'.trim()))).toList();
    return near.length == 1 ? near.single.$3 : null;
  }
}

/// `average`, `flavor`, `service`, `delivery` in tenths, as the shared rating
/// rule reads them.
Json flatRating(Json r) => {'createdAt': r['createdAt'], 'average': reviewStars10(r),
  for (final k in const ['flavor', 'service', 'delivery']) k: (r['rating'] as Map?)?[k]};

RatingTrend ratingTrendOf(Json state, DateTime now) =>
    RatingTrend.of([for (final r in asMaps(state[reviewRowsStateKey])) flatRating(r)], now);

/// One review for the phones: the name, no phone number or address.
Json reviewPhoneRow(Json r, ReviewCustomers customers) => {
  'platform': r['platform'], 'reviewId': r['reviewId'], ...flatRating(r),
  'customerName': ?customers.of(r), 'orderNumber': ?r['orderNumber'],
  'comment': r['comment'], 'products': r['products'],
  'replyStatus': replyStatusOf(r), 'replyText': (r['reply'] as Map?)?['text'],
};
