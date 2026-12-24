/// Notifications inside the POS (owner 2026-12-22): whatever Windows shows is
/// also a card in the corner of the POS, with every detail. New orders,
/// reservations and reviews keep their own centred pop-up instead. The cards
/// never cover the work: while a window is open they wait, and their time
/// does not run.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'notice.dart';

class PosNotice {
  const PosNotice({required this.id, required this.title, this.body = '', this.open = '', this.urgent = false});
  final String id, title, body, open;

  /// Stays until someone closes it.
  final bool urgent;

  List<String> get lines => [for (final l in body.split('\n')) if (l.trim().isNotEmpty) l.trim()];
}

/// The sign and the small line above the title; the same names are the
/// pictures of the Windows notification (assets/notifications, same name).
({String name, IconData icon, String kicker}) noticeLook(String category) => switch (category) {
  'order.table' || 'order.pickup' || 'order.status' => (name: 'siparis', icon: Icons.restaurant, kicker: 'SİPARİŞ'),
  'order.platform' => (name: 'online', icon: Icons.delivery_dining, kicker: 'ONLINE SİPARİŞ'),
  'reservation' => (name: 'rezervasyon', icon: Icons.event_available, kicker: 'REZERVASYON'),
  'review' || 'google' => (name: 'yorum', icon: Icons.star, kicker: 'YORUM'),
  'update' => (name: 'guncelleme', icon: Icons.system_update_alt, kicker: 'GÜNCELLEME'),
  'stock' || 'menu.availability' => (name: 'stok', icon: Icons.inventory_2, kicker: 'STOK'),
  'shift' || 'payroll' || 'personal' || 'device' || 'security' => (name: 'personel', icon: Icons.badge, kicker: 'PERSONEL'),
  'report.daily' => (name: 'rapor', icon: Icons.bar_chart, kicker: 'RAPOR'),
  'payment.error' || 'print.error' || 'command.failed' || 'sync' || 'backup' || 'pos.unavailable' =>
    (name: 'dikkat', icon: Icons.priority_high, kicker: 'DİKKAT'),
  _ => (name: 'bildirim', icon: Icons.notifications, kicker: 'BİLDİRİM'),
};

/// True when the event already opens its own pop-up in the POS.
bool hasOwnPopup(Map event) => switch ('${event['category']}') {
  'order.table' || 'order.pickup' || 'review' => true,
  // A return opens its pop-up once; reminders and its result are cards.
  'order.platform' => !'${event['eventId']}'.startsWith('tgo:return:') || '${event['eventId']}'.endsWith(':new'),
  // Bookings from the website; one taken by staff has only the card.
  'reservation' => '${event['eventId']}'.endsWith(':new') && '${event['title']}'.startsWith('Web sitesinden'),
  _ => false,
};

class PosNotices extends ChangeNotifier {
  PosNotices({this.free});

  /// False while a window covers the page.
  final bool Function()? free;

  static const stay = 15, shownAtOnce = 3;

  final List<PosNotice> _items = [];
  final Map<String, int> _left = {};
  Timer? _timer;

  /// Newest first.
  List<PosNotice> get items => List.unmodifiable(_items);

  void add(PosNotice n) {
    _items.removeWhere((x) => x.id == n.id);
    _items.insert(0, n);
    _left[n.id] = stay;
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    notifyListeners();
  }

  void _tick() {
    if (free?.call() == false) return;
    var changed = false;
    // Only a card that is on the screen uses up its time.
    for (final n in _items.take(shownAtOnce).toList()) {
      if (n.urgent) continue;
      final left = _left[n.id]! - 1;
      _left[n.id] = left;
      if (left <= 0) { _items.remove(n); _left.remove(n.id); changed = true; }
    }
    if (_items.every((n) => n.urgent)) _stop();
    if (changed) notifyListeners();
  }

  void _stop() { _timer?.cancel(); _timer = null; }

  void close(PosNotice n) {
    _items.remove(n);
    _left.remove(n.id);
    if (_items.isEmpty) _stop();
    notifyListeners();
  }

  void clear() {
    _items.clear();
    _left.clear();
    _stop();
    notifyListeners();
  }

  @override
  void dispose() { _stop(); super.dispose(); }
}

class PosNoticeStack extends StatelessWidget {
  const PosNoticeStack({super.key, required this.notices, required this.onOpen});
  final PosNotices notices;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: notices, builder: (context, _) {
    final all = notices.items, shown = all.take(PosNotices.shownAtOnce).toList();
    if (all.isEmpty) return const SizedBox.shrink();
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (all.length > 1) Padding(padding: const EdgeInsets.only(bottom: 8), child: Material(
        color: NohutBrand.green, borderRadius: BorderRadius.circular(NohutBrand.controlRadius),
        child: InkWell(key: const ValueKey('notices-clear'), borderRadius: BorderRadius.circular(NohutBrand.controlRadius),
          onTap: notices.clear, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(all.length > shown.length ? '+${all.length - shown.length} bildirim daha · Hepsini kapat' : 'Hepsini kapat',
              style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)))))),
      for (final n in shown.reversed) Padding(padding: const EdgeInsets.only(bottom: 8),
        child: PosNoticeCard(key: ValueKey('notice-${n.id}'), notice: n, onClose: () => notices.close(n),
          onOpen: () { notices.close(n); onOpen(n.open); })),
    ]);
  });
}

/// Same shape as the update card in the same corner.
class PosNoticeCard extends StatelessWidget {
  const PosNoticeCard({super.key, required this.notice, required this.onOpen, required this.onClose});
  final PosNotice notice;
  final VoidCallback onOpen, onClose;

  @override
  Widget build(BuildContext context) {
    final look = noticeLook(notice.open), lines = notice.lines;
    final tone = notice.urgent ? NoticeTone.warning : NoticeTone.ask;
    return Material(elevation: 10, color: Colors.white, clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(NohutBrand.radius),
      child: InkWell(onTap: onOpen, child: Container(width: 340, padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(NohutBrand.radius),
          border: Border.all(color: notice.urgent ? NohutBrand.warningLine : NohutBrand.line)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          NoticeIcon.tone(tone, icon: look.icon, size: 22),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(look.kicker, style: Ledger.caps),
            const SizedBox(height: 2),
            Text(notice.title, style: Ledger.title(17)),
            for (final l in lines.take(8)) Padding(padding: const EdgeInsets.only(top: 3), child: Text(l, style: Ledger.small)),
            if (lines.length > 8) Padding(padding: const EdgeInsets.only(top: 3),
              child: Text('+${lines.length - 8} satır daha', style: Ledger.small)),
          ])),
          IconButton(key: ValueKey('notice-close-${notice.id}'), tooltip: 'Kapat', visualDensity: VisualDensity.compact,
            onPressed: onClose, icon: const Icon(Icons.close, size: 18, color: NohutBrand.muted)),
        ]))));
  }
}
