// Cloud-only, permission-filtered notifications. A rejected or partial
// projection is not an empty feed. Extra server fields (including links) are
// intentionally not passed to widgets or interpreted as navigation.
class CloudNotification {
  const CloudNotification(this.id, this.title, this.body, this.createdAt, this.read);
  final String id, title, body;
  final DateTime createdAt;
  final bool read;
}

class CloudNotificationFeed {
  const CloudNotificationFeed(this.items, this.unreadCount, this.stale);
  final List<CloudNotification> items;
  final int unreadCount;
  final bool stale;

  static CloudNotificationFeed parse(Map<String, dynamic> raw) {
    final items = raw['items'], count = raw['unreadCount'], meta = raw['syncMeta'];
    if (items is! List || items.length > 100 || count is! int || count < 0 ||
        meta is! Map || meta['stale'] is! bool) {
      throw const FormatException('Bildirimler alınamadı.');
    }
    final result = <CloudNotification>[];
    final ids = <String>{};
    for (final x in items) {
      if (x is! Map || x['id'] is! String || (x['id'] as String).isEmpty ||
          !ids.add(x['id'] as String) || x['title'] is! String ||
          x['body'] is! String || x['read'] is! bool ||
          x['createdAt'] is! String) {
        throw const FormatException('Bildirimler alınamadı.');
      }
      final at = DateTime.tryParse(x['createdAt'] as String);
      if (at == null) throw const FormatException('Bildirimler alınamadı.');
      result.add(CloudNotification(x['id'] as String, x['title'] as String,
          x['body'] as String, at, x['read'] as bool));
    }
    if (count < result.where((x) => !x.read).length) {
      throw const FormatException('Bildirimler alınamadı.');
    }
    return CloudNotificationFeed(List.unmodifiable(result), count, meta['stale'] as bool);
  }
}
