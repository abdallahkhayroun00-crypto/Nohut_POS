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
  const CloudNotificationFeed(this.items, this.unreadCount, this.stale, {this.syncedAt});
  final List<CloudNotification> items;
  final int unreadCount;
  final bool stale;
  /// When Nohut POS last sent anything to the cloud; null if never.
  final DateTime? syncedAt;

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
    return CloudNotificationFeed(List.unmodifiable(result), count, meta['stale'] as bool,
        syncedAt: DateTime.tryParse('${meta['syncedAt'] ?? ''}'));
  }
}

/// "3 dakika önce", for the age of the POS data.
String agoLabel(DateTime at, {DateTime? now}) {
  final m = (now ?? DateTime.now()).toUtc().difference(at.toUtc()).inMinutes;
  return m < 1 ? 'Az önce' : m < 60 ? '$m dakika önce' : m < 2880 ? '${m ~/ 60} saat önce' : '${m ~/ 1440} gün önce';
}

/// Genel Bakış: Nohut POS has sent nothing for over an hour. It may simply be
/// closed, so this says what it means and does not call it an error.
String? posSilence(CloudNotificationFeed? feed, {DateTime? now}) {
  final at = feed?.syncedAt;
  if (at == null || (now ?? DateTime.now()).toUtc().difference(at.toUtc()).inMinutes < 60) return null;
  return 'Nohut POS’tan son bilgi ${agoLabel(at, now: now)}. Bilgisayar kapalıysa bu normaldir; '
      'açıksa Nohut POS’taki Ayarlar’dan bulut bağlantısına bakın.';
}
