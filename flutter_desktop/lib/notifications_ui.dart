/// Ayarlar › Bildirimler › Bildirim geçmişi (spec §23.5, N2).
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'notification_center.dart';
import 'notification_events.dart';
import 'pos_logic.dart';
import 'pos_store.dart';
import 'review_sync_service.dart' show notificationsStateKey;

class NotificationHistoryPanel extends StatefulWidget {
  const NotificationHistoryPanel({super.key, required this.store});
  final PosStore store;
  @override
  State<NotificationHistoryPanel> createState() => _NotificationHistoryPanelState();
}

class _NotificationHistoryPanelState extends State<NotificationHistoryPanel> {
  String? category;
  bool onlyUnread = false;
  String query = '';

  bool _inCategory(Json r) =>
      (notificationCategories['${r['category']}']?.clients.contains('windows') ?? true) &&
      (category == null || r['category'] == category);

  bool _matches(Json r) => _inCategory(r) &&
      "${r['title']} ${r['body'] ?? ''}".toLowerCase().contains(query);


  void _markRead(bool Function(Json) where) {
    final snap = widget.store.read(), next = copyJson(snap.data);
    next[notificationsStateKey] = updateNotifications(
        next[notificationsStateKey] as List?, where, (r) => r['read'] = true);
    widget.store.replace(next, snap.revision);
    setState(() {});
  }

  static String _time(Object? iso) {
    final t = DateTime.tryParse('$iso')?.toLocal();
    if (t == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.day)}.${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final filtered = asMaps(widget.store.read().data[notificationsStateKey])
        .reversed.where(_matches).toList();
    final rows = filtered.where((r) => !onlyUnread || r['read'] != true).take(200);
    final unread = unreadNotifications(filtered);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
          hintText: 'Bildirimlerde ara'),
        onChanged: (text) => setState(() => query = text.trim().toLowerCase()),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        FilterChip(label: const Text('Sadece okunmamış'),
          selected: onlyUnread, onSelected: (v) => setState(() => onlyUnread = v)),
        Text('Okunmamış: $unread',
            style: const TextStyle(color: NohutBrand.green, fontWeight: FontWeight.w700)),
        LayoutBuilder(builder: (context, c) => SizedBox(width: c.maxWidth < 260 ? c.maxWidth : 260, child: DropdownButton<String?>(
          isDense: true,
          isExpanded: true,
          value: category,
          hint: const Text('Tüm kategoriler'),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('Tüm kategoriler')),
            for (final e in notificationCategories.entries)
              if (e.value.clients.contains('windows'))
                DropdownMenuItem<String?>(value: e.key, child: Text(e.value.label)),
          ],
          onChanged: (v) => setState(() => category = v),
        ))),
        TextButton(
          key: const ValueKey('notifications-mark-all'),
          onPressed: unread == 0 ? null : () => _markRead(_matches),
          child: Text(query.isEmpty && category == null ? 'Tümünü okundu say' : 'Sonuçları okundu say'),
        ),
      ]),
      const SizedBox(height: 10),
      if (rows.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Center(child: Text(
          onlyUnread || query.isNotEmpty ? 'Bu filtreye uygun bildirim yok.' : 'Henüz bildirim yok.'))),
      for (final r in rows)
        Card(
          color: r['read'] == true ? Colors.white :
              r['severity'] == 'high' ? const Color(0xffFFF2EC) : const Color(0xffEDF6EF),
          child: ListTile(
          isThreeLine: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
          leading: Icon(
            r['severity'] == 'high' ? Icons.error_outline : Icons.notifications_none,
            color: r['read'] == true ? NohutBrand.muted
                : r['severity'] == 'high' ? const Color(0xff9b2c22) : NohutBrand.green),
          title: Text('${r['title']}', style: TextStyle(
              fontWeight: r['read'] == true ? FontWeight.w400 : FontWeight.w700)),
          subtitle: Text([
            notificationCategories['${r['category']}']?.label ?? '${r['category']}',
            _time(r['createdAt']),
            if ('${r['body'] ?? ''}'.isNotEmpty) '${r['body']}',
          ].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: r['read'] == true ? null : TextButton(
            onPressed: () => _markRead((x) => x['eventId'] == r['eventId']),
            child: const Text('Okundu'),
          ),
        )),
    ]);
  }
}
