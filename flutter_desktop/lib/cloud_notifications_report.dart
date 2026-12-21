/// Live notifications for the cloud phones (owner 2026-12-21). The cloud list
/// used to be filled by the first sync only, so phones got nothing new.
/// Reads the durable Windows history (`state['notifications']`): orders,
/// reservations, reviews, print/payment problems, daily report. Who is
/// alerted (Varım, role, permission) is decided in the cloud.
library;

import 'notification_center.dart';
import 'notification_events.dart';
import 'pos_logic.dart';
import 'pos_store.dart';
import 'review_sync_service.dart' show notificationsStateKey;

String _cut(String s, int max) => s.length <= max ? s : '${s.substring(0, max - 1)}…';

/// History rows of the last 24 hours that are not in [sent], oldest first.
List<Map<String, Object?>> cloudNotificationItems(Json state, DateTime now, Set<String> sent) {
  final floor = now.toUtc().subtract(const Duration(hours: 24));
  final items = <Map<String, Object?>>[];
  for (final r in asMaps(state[notificationsStateKey])) {
    final id = '${r['eventId'] ?? ''}'.trim(), title = '${r['title'] ?? ''}'.trim();
    final cat = notificationCategories['${r['category']}'];
    final at = DateTime.tryParse('${r['createdAt'] ?? ''}');
    final recipient = r['recipientEmployeeId'];
    if (id.isEmpty || id.length > 160 || title.isEmpty || sent.contains(id) || cat == null ||
        cat.windowsOnly || at == null || at.isBefore(floor)) continue;
    // A personal event without its employee would reach everybody.
    if (r['category'] == 'personal' && recipient is! int) continue;
    final permission = r['permission'] as String? ?? cat.permission;
    items.add({
      'id': id, 'category': '${r['category']}',
      'severity': switch ('${r['severity'] ?? 'normal'}') { 'high' => 'urgent', 'low' => 'info', _ => 'warning' },
      if (permission != null) 'requiredPermission': permission,
      'clients': cat.clients,
      if (recipient is int) 'recipientEmployeeId': recipient,
      'title': _cut(title, 200), 'body': _cut('${r['body'] ?? ''}', 500),
      'createdAt': at.toUtc().toIso8601String(),
    });
    if (items.length == 50) break;
  }
  return items;
}

/// Sends new history rows once per run of the POS. The cloud ignores rows it
/// already has, so a restart never alerts twice.
class CloudNotificationReporter {
  final _sent = <String>{};

  Future<int> push({
    required ({Json data, int revision}) snapshot,
    required DateTime now,
    required Future<int> Function(Map<String, Object?> payload) report,
    required Future<void> Function() flush,
  }) async {
    final items = cloudNotificationItems(snapshot.data, now, _sent);
    if (items.isEmpty || snapshot.revision < 1) return 0;
    final queued = await report({'sourceRevision': snapshot.revision, 'items': items});
    _sent.addAll([for (final i in items) '${i['id']}']);
    if (queued > 0) await flush();
    return items.length;
  }
}

/// New Google reviews of the last day become a "Yeni Yorum" notification, like
/// the Trendyol ones. The history keeps the id, so each review alerts once.
/// No reviewer name.
List<String> recordGoogleReviewNotifications(PosStore store, List<Json> reviews, DateTime now) {
  const stars = {'ONE': 1, 'TWO': 2, 'THREE': 3, 'FOUR': 4, 'FIVE': 5};
  final snap = store.read();
  final known = {for (final r in asMaps(snap.data[notificationsStateKey])) '${r['eventId']}'};
  final fresh = <Json>[];
  for (final r in reviews) {
    final id = '${r['reviewId'] ?? ''}';
    final at = DateTime.tryParse('${r['createTime'] ?? ''}')?.toUtc();
    final event = 'review:google:$id';
    if (id.isEmpty || at == null || now.toUtc().difference(at) > const Duration(hours: 24) ||
        known.contains(event)) continue;
    final n = stars['${r['starRating']}'];
    fresh.add({
      'eventId': event, 'category': 'review', 'severity': n != null && n <= 2 ? 'high' : 'normal',
      // Found now: Google is read every 10 minutes and can publish later.
      'createdAt': now.toUtc().toIso8601String(),
      'title': 'Yeni Yorum · Google',
      'body': _cut([if (n != null) '$n ★', if ('${r['comment'] ?? ''}'.trim().isNotEmpty) '${r['comment']}'.trim()].join(' '), 160),
      'ref': {'kind': 'review', 'key': 'google:$id'}, 'permission': 'reviews.reply',
    });
  }
  if (fresh.isEmpty) return const [];
  final next = copyJson(snap.data);
  final (rows, added) = addNotifications(next[notificationsStateKey] as List?, fresh);
  next[notificationsStateKey] = rows;
  return store.replace(next, snap.revision).ok ? added : const [];
}
