
import 'tr.dart';
import 'models.dart' show orderTotal;
import 'online_board.dart' show onlineCancelled, onlineLane, onlineStatusLabel, platformColor;
import 'open_accounts.dart';
import 'order_sheet.dart';
import 'pos_api.dart' show Json, money, rows;
import 'style.dart';
import 'tables_board.dart';

export 'order_sheet.dart' show LiveAct;

/// "Şu Anki Siparişler" (owner 2026-12-23): what is open right now, Masa,
/// Gel-Al and online in one list on the home page of Personel and Yönetici,
/// with "Ürün Ekle" and "Ödeme Al" on the row itself.
/// "Nakit" takes the whole rest in cash without the payment page.
/// "Teslim Edildi" stops the late alert; the bill stays open until paid.
bool isOnline(Json o) => !const {'Masa', 'Gel-Al'}.contains(o['source']);

/// Oldest first. An open account (veresiye) of an earlier day is not a current
/// order: it stays under Açık Hesaplar.
List<Json> liveOrders({required List<Json> orders, required List<Json> platforms,
    List<OpenAccount> accounts = const [], required DateTime now}) {
  String day(DateTime t) => t.toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10);
  final credit = {for (final a in accounts) for (final o in a.orders) o['id']}, today = day(now);
  bool current(Json o) {
    if (!credit.contains(o['id'])) return true;
    final at = DateTime.tryParse('${o['createdAt'] ?? ''}');
    // Taken before midnight is still current after it.
    return at != null && (day(at) == today || now.difference(at).inHours < 6);
  }
  return [
    ...openOf(orders, 'Masa'),
    for (final o in openOf(orders, 'Gel-Al')) if (current(o)) o,
    for (final o in platforms) if (onlineLane(o) < 3 && !onlineCancelled(o)) {...o, 'source': o['source'] ?? 'Trendyol Go'},
  ]..sort((a, b) => boardMinutes(b, now).compareTo(boardMinutes(a, now)));
}

class LiveOrdersCard extends StatefulWidget {
  const LiveOrdersCard({super.key, required this.orders, required this.now, required this.onAct,
    required this.onPlatform, required this.onAll, this.enabled = true, this.limit = 4, this.refused = const []});
  final List<Json> orders;
  final DateTime now;
  final void Function(Json order, LiveAct act) onAct;
  final ValueChanged<Json> onPlatform;
  final VoidCallback onAll;
  /// False while offline: the buttons wait, reading still works.
  final bool enabled;
  final int limit;
  /// Orders sent while Nohut POS was off that it did not take.
  final List<Json> refused;

  @override
  State<LiveOrdersCard> createState() => _LiveOrdersCardState();
}

class _LiveOrdersCardState extends State<LiveOrdersCard> {
  /// null = all, else Masa / Gel-Al / Online.
  String? only;

  static const _small = Size(0, 44), _tight = EdgeInsets.symmetric(horizontal: 10);

  /// The quick window first; its buttons are those of the row.
  Future<void> _quick(Json o) async {
    final act = await showQuickOrder(context, o, now: widget.now, enabled: widget.enabled);
    if (act != null && mounted) widget.onAct(o, act);
  }

  static String _kind(Json o) => isOnline(o) ? 'Online' : '${o['source']}';

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, all = widget.orders;
    final counts = {for (final k in const ['Masa', 'Gel-Al', 'Online']) k: all.where((o) => _kind(o) == k).length};
    final pick = (counts[only] ?? 0) == 0 ? null : only;
    final list = [for (final o in all) if (pick == null || _kind(o) == pick) o];
    final due = all.where((o) => !isOnline(o)).fold<int>(0, (n, o) => n + boardDue(o));
    return Card(
      key: const ValueKey('live-orders'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 4), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Şu Anki Siparişler', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(
                fontFamily: 'Barlow', fontSize: 17, fontWeight: FontWeight.w700, color: nc.heading)),
            if (due > 0) Text('Tahsil edilecek ${money(due)}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Barlow', fontSize: 13, color: nc.muted)),
          ])),
          TextButton(key: const ValueKey('live-all'), onPressed: widget.onAll, child: const Text('Tümü')),
        ])),
        for (final w in widget.refused) Container(
          key: ValueKey('live-refused-${w['requestId']}'),
          margin: const EdgeInsets.fromLTRB(16, 2, 16, 8), padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: nc.danger.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.error_outline, size: 19, color: nc.danger),
            const SizedBox(width: 8),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${w['source'] == 'Masa' ? 'Masa ${w['table']}' : 'Gel-Al'} siparişi kasada kaydedilmedi',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: nc.danger)),
              Text(['${w['by'] ?? ''}', '${w['message'] ?? 'Siparişi yeniden girin.'}'].where((t) => t.isNotEmpty).join(' · '),
                style: TextStyle(fontSize: 12.5, color: nc.ink)),
            ])),
          ])),
        if (all.isEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: Text('Şu an açık sipariş yok.', style: TextStyle(color: nc.muted))) else ...[
          if (counts.values.where((n) => n > 0).length > 1) Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Wrap(spacing: 8, runSpacing: 4, children: [
              for (final MapEntry(key: k, value: n) in counts.entries) if (n > 0)
                ChoiceChip(key: ValueKey('live-only-$k'), label: Text('$k · $n'), selected: pick == k,
                    showCheckmark: false, visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => only = pick == k ? null : k)),
            ])),
          for (final o in list.take(widget.limit)) ...[Divider(height: 1, color: nc.outline), _row(context, o)],
          if (list.length > widget.limit) ...[
            Divider(height: 1, color: nc.outline),
            TextButton(key: const ValueKey('live-more'), onPressed: widget.onAll,
                child: Text('${list.length - widget.limit} sipariş daha')),
          ],
        ],
      ]),
    );
  }

  Widget _row(BuildContext context, Json o) {
    final nc = context.nohut, online = isOnline(o), masa = o['source'] == 'Masa';
    final mins = boardMinutes(o, widget.now), lane = online ? onlineLane(o) : 0;
    final late = online ? (lane == 0 && mins >= 5 || lane == 1 && mins >= lateAfterMinutes) : boardLate(o, widget.now);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = online ? platformColor('${o['source']}') : nc.heading;
    final tone = online && dark ? Color.lerp(base, Colors.white, .45)! : base;
    final due = online ? 0 : boardDue(o), total = online && o['totalCents'] is num ? (o['totalCents'] as num).toInt() : orderTotal(o);
    final who = '${o['customerName'] ?? o['guestName'] ?? ''}'.trim();
    final number = '${o['dailyNumber'] ?? o['orderNumber'] ?? o['id'] ?? ''}';
    final daily = o['dailyNumber'];
    final receipt = !online && o['waitingOrder'] != true && daily is int && daily > 0
        ? '#${daily.toString().padLeft(4, '0')}' : null;
    final title = masa ? 'Masa ${o['table'] ?? '—'}' : online ? '${o['source']} #$number'
        : 'Gel-Al${who.isEmpty ? '' : ' · $who'}';
    final items = boardItems(online ? {'batches': [{'lines': o['lines']}]} : o);
    final local = !online && o['id'] is int, settled = local && total > 0 && due == 0;
    final waiting = rows(o['waitingPayments']).isNotEmpty;
    final delivered = !online && o['deliveredAt'] != null;
    final person = orderPerson(o);
    final state = online ? onlineStatusLabel(o) : delivered && due > 0 && !waiting ? 'Teslim edildi' : boardStatus(o).$1;
    return InkWell(
      key: ValueKey('live-order-${online ? number : o['id']}'),
      onTap: () => online ? widget.onPlatform(o) : _quick(o),
      child: Container(
        decoration: late ? BoxDecoration(color: nc.danger.withValues(alpha: .06),
          border: BorderDirectional(start: BorderSide(color: nc.danger, width: 4))) : null,
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 12, 10), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(width: 38, height: 38, decoration: BoxDecoration(color: tone.withValues(alpha: .12), borderRadius: BorderRadius.circular(11)),
            child: Icon(online ? Icons.delivery_dining_outlined : masa ? Icons.table_restaurant_outlined : Icons.shopping_bag_outlined,
                size: 21, color: tone)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: nc.ink)),
            Text('${receipt == null ? '' : '$receipt · '}${boardDuration(mins)} · ${late ? 'Gecikti' : state}${o['waitingItems'] is int ? ' · +${o['waitingItems']} kasayı bekliyor' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: late ? nc.danger : nc.muted, fontWeight: late ? FontWeight.w700 : null)),
            if (items.isNotEmpty) Text(items, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: nc.muted)),
            // Who took it; online who ordered (owner 2026-12-24).
            if (person.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Row(children: [
              Icon(Icons.person, size: 15, color: tone), const SizedBox(width: 4),
              Expanded(child: Text('$person¦', key: ValueKey('live-person-${online ? number : o['id']}'), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: tone))),
            ])),
          ])),
          const SizedBox(width: 8),
          Text(money(due > 0 ? due : total), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: nc.ink)),
          Icon(Icons.chevron_right, size: 20, color: nc.muted),
        ]),
        if (local && !delivered) Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(
          key: ValueKey('live-deliver-${o['id']}'),
          style: OutlinedButton.styleFrom(minimumSize: _small, padding: _tight, foregroundColor: nc.success,
              side: BorderSide(color: nc.success, width: 1.4)),
          onPressed: widget.enabled ? () => widget.onAct(o, LiveAct.deliver) : null,
          icon: const Icon(Icons.room_service_outlined, size: 19), label: const Text('Teslim Edildi'))),
        if (local) Padding(padding: const EdgeInsets.only(top: 8), child: LayoutBuilder(builder: (context, box) {
          // Three buttons on a narrow phone: words only.
          final icons = due == 0 || box.maxWidth >= 400;
          Widget button(String key, IconData icon, String label, LiveAct act, {ButtonStyle? style, bool on = true}) {
            final text = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis), press = widget.enabled && on ? () => widget.onAct(o, act) : null;
            final id = ValueKey('live-$key-${o['id']}');
            final plain = OutlinedButton.styleFrom(minimumSize: _small, padding: icons ? _tight : const EdgeInsets.symmetric(horizontal: 4));
            return Expanded(child: style == null
              ? icons ? OutlinedButton.icon(key: id, style: plain, onPressed: press, icon: Icon(icon, size: 18), label: text)
                  : OutlinedButton(key: id, style: plain, onPressed: press, child: text)
              : icons ? FilledButton.icon(key: id, style: style, onPressed: press, icon: Icon(icon, size: 18), label: text)
                  : FilledButton(key: id, style: style, onPressed: press, child: text));
          }
          final green = FilledButton.styleFrom(minimumSize: _small, padding: icons ? _tight : const EdgeInsets.symmetric(horizontal: 4));
          return Row(children: [
            button('add', Icons.add, 'Ürün Ekle¦kısa', LiveAct.add),
            if (due > 0) ...[
              const SizedBox(width: 8),
              button('cash', Icons.payments_outlined, 'Nakit', LiveAct.cash),
              const SizedBox(width: 8),
              button('pay', Icons.point_of_sale_outlined, 'Ödeme Al', LiveAct.pay, style: green),
            ] else if (masa) ...[
              const SizedBox(width: 8),
              settled ? button('close', Icons.task_alt, 'Masayı Kapat', LiveAct.close, on: !waiting,
                  style: FilledButton.styleFrom(minimumSize: _small, padding: _tight, backgroundColor: NohutStyle.gold, foregroundColor: Colors.white))
                : button('pay', Icons.point_of_sale_outlined, 'Ödeme Al', LiveAct.pay, on: false, style: green),
            ],
          ]);
        })),
      ])),
    );
  }
}
