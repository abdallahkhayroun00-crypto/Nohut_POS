import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/cloud_notifications_report.dart';
import 'package:nohut_falafel_desktop/notification_events.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';

void main() {
  final now = DateTime.utc(2026, 12, 21, 18);
  late Directory dir;
  late PosStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('nohut-notices');
    store = PosStore(databaseFile: '${dir.path}/db');
    expect(store.replace({
      ...emptyPosState(),
      'staffNotices': [{'id': 'n1', 'at': now.toIso8601String(), 'action': 'Yeni sipariş', 'table': 4, 'orderId': 9, 'staff': 'Test A'}],
    }, store.read().revision).ok, true);
  });
  tearDown(() { store.dispose(); dir.deleteSync(recursive: true); });

  test('a new table order reaches the cloud once and flushes push once', () async {
    recordOperationalNotifications(store, clock: () => now);
    final reporter = CloudNotificationReporter();
    final sent = <Map>[];
    var flushes = 0, fail = true;
    Future<int> push() {
      final s = store.read();
      return reporter.push(snapshot: (data: s.data, revision: s.revision), now: now,
        report: (p) async {
          if (fail) throw StateError('offline');
          sent.addAll((p['items'] as List).cast<Map>());
          return 1;
        }, flush: () async => flushes++);
    }
    await expectLater(push(), throwsStateError);
    fail = false;
    expect(await push(), 1, reason: 'an offline try is retried');
    expect(await push(), 0);
    expect(sent.single['id'], 'staff:n1');
    expect(sent.single['requiredPermission'], 'tables.view');
    expect(sent.single['clients'], containsAll(['personel', 'yonetici']));
    expect(flushes, 1);
  });

  test('old, Windows-only and unaddressed personal rows stay on the POS', () {
    Json row(String id, String cat, {DateTime? at, int? to}) => {'eventId': id, 'category': cat, 'title': 'T' * 300,
      'createdAt': (at ?? now).toIso8601String(), if (to != null) 'recipientEmployeeId': to};
    final items = cloudNotificationItems({'notifications': [
      row('old', 'order.table', at: now.subtract(const Duration(hours: 25))),
      row('backup', 'backup'), row('p0', 'personal'), row('p2', 'personal', to: 2),
    ]}, now, {});
    expect(items.single['id'], 'p2');
    expect(items.single['recipientEmployeeId'], 2);
    expect((items.single['title'] as String).length, 200);
  });

  test('a new Google review notifies once, without the reviewer; an old one never', () {
    final reviews = [
      {'reviewId': 'g1', 'starRating': 'TWO', 'comment': 'Geç geldi', 'reviewer': {'displayName': 'Gizli'},
        'createTime': now.subtract(const Duration(hours: 1)).toIso8601String()},
      {'reviewId': 'g0', 'starRating': 'FIVE', 'createTime': now.subtract(const Duration(days: 3)).toIso8601String()},
    ];
    expect(recordGoogleReviewNotifications(store, reviews, now), ['review:google:g1']);
    expect(recordGoogleReviewNotifications(store, reviews, now), isEmpty);
    final item = cloudNotificationItems(store.read().data, now, {}).singleWhere((i) => i['category'] == 'review');
    expect(item['title'], 'Yeni Yorum · Google');
    expect(item['body'], '2 ★ Geç geldi');
    expect(item['severity'], 'urgent');
    expect('$item', isNot(contains('Gizli')));
  });
}
