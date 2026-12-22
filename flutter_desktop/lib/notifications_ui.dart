/// Notification history behind the bell of the top bar (spec §23.5, N2;
/// moved out of Ayarlar on 2026-12-22).
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'notification_center.dart';
import 'notification_events.dart';
import 'pos_logic.dart';
import 'pos_store.dart';
import 'review_sync_service.dart' show notificationsStateKey;

class NotificationHistoryPanel extends StatefulWidget {
  const NotificationHistoryPanel({super.key, required this.store, this.onOpen});
  final PosStore store;
  final ValueChanged<String>? onOpen;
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

  static String _day(Object? iso) {
    final t = DateTime.tryParse('$iso')?.toLocal(), now = DateTime.now();
    if (t == null) return '';
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
    return days == 0 ? 'Bugün' : days == 1 ? 'Dün' : _time(iso).split(' ').first;
  }

  void _open(Json r) {
    if (r['read'] != true) _markRead((x) => x['eventId'] == r['eventId']);
    widget.onOpen?.call('${r['category']}');
  }

  @override
  Widget build(BuildContext context) {
    final filtered = asMaps(widget.store.read().data[notificationsStateKey])
        .reversed.where(_matches).toList();
    final rows = filtered.where((r) => !onlyUnread || r['read'] != true).take(200).toList();
    final unread = unreadNotifications(filtered);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        decoration: const InputDecoration(prefixIcon: Icon(Icons.search), isDense: true,
          hintText: 'Bildirimlerde ara'),
        onChanged: (text) => setState(() => query = text.trim().toLowerCase()),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        FilterChip(label: Text('Okunmamış · $unread'),
          selected: onlyUnread, onSelected: (v) => setState(() => onlyUnread = v)),
        SizedBox(width: 190, child: DropdownButton<String?>(
          isDense: true,
          isExpanded: true,
          value: category,
          hint: const Text('Tüm kategoriler'),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('Tüm kategoriler')),
            for (final e in notificationCategories.entries)
              if (e.value.clients.contains('windows'))
                DropdownMenuItem<String?>(value: e.key, child: Text(e.value.label, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => category = v),
        )),
        TextButton(
          key: const ValueKey('notifications-mark-all'),
          onPressed: unread == 0 ? null : () => _markRead(_matches),
          child: Text(query.isEmpty && category == null ? 'Tümünü okundu say' : 'Sonuçları okundu say'),
        ),
      ]),
      if (rows.isEmpty) Padding(padding: const EdgeInsets.all(28), child: Center(child: Text(
          onlyUnread || query.isNotEmpty ? 'Bu filtreye uygun bildirim yok.' : 'Henüz bildirim yok.', style: Ledger.small))),
      for (final (i, r) in rows.indexed) ...[
        if (i == 0 || _day(rows[i - 1]['createdAt']) != _day(r['createdAt']))
          Padding(padding: const EdgeInsets.fromLTRB(0, 18, 0, 6),
            child: Text(_day(r['createdAt']).toUpperCase(), style: Ledger.caps)),
        InkWell(key: ValueKey('notification-${r['eventId']}'), onTap: () => _open(r), child: Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
          decoration: BoxDecoration(border: Border(
            left: BorderSide(width: 3, color: r['read'] == true ? Colors.transparent
                : r['severity'] == 'high' ? Ledger.debit : NohutBrand.green),
            bottom: const BorderSide(color: Ledger.ruleSoft))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${r['title']}', style: TextStyle(fontSize: 14.5, color: Ledger.ink,
                fontWeight: r['read'] == true ? FontWeight.w400 : FontWeight.w700)),
              if ('${r['body'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2),
                child: Text('${r['body']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: Ledger.small)),
            ])),
            const SizedBox(width: 10),
            Text(_time(r['createdAt']).split(' ').last, style: Ledger.figure(12.5, color: Ledger.muted, weight: FontWeight.w500)),
          ]))),
      ],
    ]);
  }
}

/// The bell of the top bar (owner 2026-12-22): how many are new, and the list.
class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key, required this.store, required this.onOpen, required this.onChanged, this.alert});
  final PosStore store;
  /// Opens the place the notification is about (its category).
  final ValueChanged<String> onOpen;
  final VoidCallback onChanged;
  /// Shown above the list, e.g. a cloud sync problem.
  final Widget? alert;

  Future<void> _show(BuildContext context) async {
    final picked = await showGeneralDialog<String>(context: context, barrierDismissible: true,
      barrierLabel: 'Bildirimleri kapat', barrierColor: Colors.black26,
      transitionDuration: const Duration(milliseconds: 180),
      transitionBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero)
            .animate(CurvedAnimation(parent: a, curve: Curves.easeOut)), child: child),
      pageBuilder: (ctx, _, _) => Align(alignment: Alignment.centerRight, child: Material(
        key: const ValueKey('notification-panel'), color: Colors.white,
        child: SizedBox(width: MediaQuery.sizeOf(ctx).width.clamp(0, 460).toDouble(), height: double.infinity,
          child: Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(22, 20, 10, 12), child: Row(children: [
              Expanded(child: Text('Bildirimler', style: Ledger.title(24))),
              IconButton(tooltip: 'Kapat', onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
            ])),
            Expanded(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                ?alert,
                NotificationHistoryPanel(store: store, onOpen: (c) => Navigator.pop(ctx, c)),
              ]))),
          ])))));
    onChanged();
    if (picked != null) onOpen(picked);
  }

  @override
  Widget build(BuildContext context) {
    final rows = [for (final r in asMaps(store.read().data[notificationsStateKey]))
      if (notificationCategories['${r['category']}']?.clients.contains('windows') ?? true) r];
    final unread = unreadNotifications(rows);
    return IconButton(key: const ValueKey('notification-bell'),
      tooltip: unread == 0 ? 'Bildirimler' : '$unread okunmamış bildirim',
      onPressed: () => _show(context),
      icon: Badge(isLabelVisible: unread > 0, label: Text(unread > 99 ? '99+' : '$unread'),
        backgroundColor: Ledger.debit,
        child: Icon(unread > 0 ? Icons.notifications_active_outlined : Icons.notifications_none, color: NohutBrand.green)));
  }
}
