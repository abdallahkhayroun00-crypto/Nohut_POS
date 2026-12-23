// Yemeksepeti / Migros reviews heard by the restaurant phone. Synthetic data.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_projection_reporter.dart';
import 'package:nohut_falafel_desktop/event_popup.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'package:nohut_falafel_desktop/review_repository.dart';
import 'package:nohut_falafel_desktop/review_sync_service.dart';

void main() {
  final now = DateTime.utc(2026, 12, 23, 20);
  Json row(String id, {String platform = 'yemeksepeti', Object? average = 20, String comment = 'Soğuk geldi', DateTime? at}) => {
    'platform': platform, 'reviewId': id, 'average': average, 'comment': comment,
    'createdAt': (at ?? now.subtract(const Duration(minutes: 1))).toIso8601String()};

  test('kept once, alerted once, shown to phones, never waiting for a reply', () async {
    final dir = Directory.systemTemp.createTempSync('heard');
    final store = PosStore(databaseFile: '${dir.path}/pos.db');
    addTearDown(() {
      store.dispose(); // Windows cannot delete an open SQLite file.
      dir.deleteSync(recursive: true);
    });
    final popups = <Json>[];
    final sync = ReviewSyncService(store, apiFactory: () => null, clock: () => now, onNewReviews: popups.addAll);
    addTearDown(sync.dispose);
    sync.addHeard([row('a1'), row('b1', platform: 'migros_yemek', average: null, comment: 'Güzel'),
      row('old', at: now.subtract(const Duration(days: 9))), row('x', platform: 'baska'), row('y', comment: ' '), 'bozuk']);
    final rev = store.read().revision;
    sync.addHeard([row('a1'), row('b1', platform: 'migros_yemek', average: null, comment: 'Güzel')]);
    expect(store.read().revision, rev, reason: 'nothing new writes nothing');

    final data = store.read().data;
    final rows = asReviewRows(data[reviewRowsStateKey]);
    expect(rows.map((r) => r['reviewId']), unorderedEquals(['a1', 'b1', 'old']));
    // Same id as the server's alert, so the phones are told once.
    expect(popups.map((e) => e['eventId']), ['review:yemeksepeti:phone:phone:a1', 'review:migros_yemek:phone:phone:b1']);
    expect(popups.first['title'], 'Yeni Yorum · Yemeksepeti');
    expect(popups.first['body'], '2.0 ★ Soğuk geldi');
    expect(reviewStats(rows).waiting, 0);
    final sent = platformReviewsPayload(data, 1, now);
    expect((sent['reviews'] as List).first, containsPair('replyStatus', 'external'));
    expect(reviewEvent([popups.first]).kicker, 'DÜŞÜK PUANLI YORUM · YEMEKSEPETİ');
    expect(reviewEvent([popups.last]).kicker, 'YENİ YORUM · MİGROS YEMEK');
    expect(reviewEvent(popups).kicker, contains('ONLİNE'));
  });
}
