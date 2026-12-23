import 'dart:async';

import 'package:flutter/material.dart';

import 'brand.dart';
import 'nohut_ui.dart';
import 'order_reporting.dart';
import 'pos_logic.dart';
import 'platform_statement.dart' show statementSources;
import 'platform_statement_ui.dart';
import 'trendyol_go_readonly.dart';
import 'trendyol_go_ui.dart';
import 'notice.dart';
import 'trendyol_returns.dart';
import 'trendyol_returns_ui.dart';

const onlinePartners = {
  'Trendyol Go': (
    label: 'Trendyol Go',
    url: 'https://partner.tgoyemek.com/',
  ),
  'Yemeksepeti': (
    label: 'Yemeksepeti',
    url: 'https://partner-app.yemeksepeti.com/',
  ),
  'Migros Yemek': (
    label: 'Migros Yemek',
    url: 'https://restoran.migrosonline.com/login',
  ),
};

class OnlineOrders extends StatefulWidget {
  const OnlineOrders({
    super.key,
    required this.integration,
    required this.businessDay,
    required this.orders,
    required this.onReprint,
    required this.initialSource,
    this.statementState,
    this.onEditStatement,
    this.showReturns = false,
  });

  /// Opens on the return requests.
  final bool showReturns;

  final TrendyolGoReadonly integration;
  final String businessDay, initialSource;
  final List<Json> orders;
  final ValueChanged<Json> onReprint;
  final Json? statementState;
  final bool Function(void Function(Json state))? onEditStatement;

  @override
  State<OnlineOrders> createState() => _OnlineOrdersState();
}

class _OnlineOrdersState extends State<OnlineOrders> {
  // Refreshes the waiting-time badges on active orders.
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  late String source = widget.initialSource;
  bool history = false;
  late bool returnsView = widget.showReturns;
  String query = '', status = '';
  String? selectedDay;
  Future<void> _pickDate() async {
    final today = DateTime.parse(widget.businessDay);
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      initialDate: DateTime.tryParse(selectedDay ?? '') ?? today,
    );
    if (date != null && mounted) {
      setState(() => selectedDay = date.toIso8601String().substring(0, 10));
    }
  }

  Future<void> _applyAction(Json order, String action) async {
    if (!widget.integration.canWrite || widget.integration.writing) return;
    int? reasonId;
    String? explanation;
    int? preparationMinutes;
    if (action == 'cancel') {
      const reasons = tgoCancelReasons;
      reasonId = await showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Sipariş iptal nedeni'),
          children: [
            for (final entry in reasons.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, entry.key),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('${entry.key} · ${entry.value}'),
                ),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Vazgeç'),
            ),
          ],
        ),
      );
      if (reasonId == null || !mounted) return;
      explanation = reasons[reasonId];
    } else if (action == 'accept') {
      final suggested = order['preparationMinutes'];
      var minutes = suggested is int && suggested >= 1 && suggested <= 120
          ? '$suggested' : '20';
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Kabul Et · Hazırlama Süresi'),
          content: SizedBox(
            width: 360,
            child: TextFormField(
              key: const ValueKey('tgo-preparation-minutes'),
              initialValue: minutes,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Hazırlama süresi (dakika, 1-120)'),
              onChanged: (next) => minutes = next,
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(ctx, minutes),
              child: const Text('Devam Et')),
          ],
        ),
      );
      if (result == null || !mounted) return;
      preparationMinutes = int.tryParse(result.trim());
      if (preparationMinutes == null ||
          preparationMinutes < 1 || preparationMinutes > 120) {
        ScaffoldMessenger.of(context).showSnackBar(
          noticeBar('Hazırlama süresi 1-120 dakika arasında olmalı.'),
        );
        return;
      }
    }
    final caption = switch (action) {
      'accept' => 'Kabul Et',
      'ready' => 'Hazır',
      _ => 'Siparişi İptal Et',
    };
    final total = order['totalCents'];
    final confirmed = await askNotice(context, '$caption · Onay', [
      'Platform siparişi #${order['orderNumber']}',
      if ('${order['customerName'] ?? ''}'.isNotEmpty) 'Müşteri: ${order['customerName']}',
      if (total is int) 'Tutar: ${formatTry(total)}',
      if (preparationMinutes != null) 'Hazırlama süresi: $preparationMinutes dk',
      if (explanation != null) 'Neden: $explanation',
      'Bu işlem doğrudan platform API’sine gönderilir. Sipariş durumu platform tarafından onaylanmadan değişmez.',
    ].join('\n'), items: [for (final l in asMaps(order['lines'])) '${l['qty'] ?? 1} × ${l['name'] ?? 'Ürün'}'],
      confirm: caption, tone: action == 'accept' || action == 'ready' ? NoticeTone.ask : NoticeTone.danger);
    if (!confirmed || !mounted) return;
    try {
      final verified = await widget.integration.updateOrder(
        order, action,
        reasonId: reasonId,
        explanation: explanation,
        preparationMinutes: preparationMinutes,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(noticeBar(verified
              ? 'Platform durumu API üzerinden doğrulandı.'
              : 'İşlem API’ye gönderildi ancak son durum doğrulanamadı. '
                  'Tekrar göndermeden önce Partner Paneli’ni kontrol edin.'));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(noticeBar('Platform işlemi tamamlanamadı: $e', tone: NoticeTone.danger));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final integration = widget.integration;
    final orders =
        widget.orders.where((order) {
          if (order['testPackage'] == true) return false;
          if (source != 'Tümü' && source != provider(order)) return false;
          final stamp = DateTime.tryParse('${order['createdAt']}');
          if (stamp == null) return false;
          final day = istanbulDay(stamp);
          if ((!history && day != widget.businessDay) ||
              (history && day.compareTo(widget.businessDay) >= 0) ||
              (history && selectedDay != null && day != selectedDay))
            return false;
          if (history && status.isNotEmpty && status != order['status'])
            return false;
          return query.isEmpty ||
              [
                order['orderNumber'],
                order['orderCode'],
                displayOrderNumber(order),
              ].any((value) => '${value ?? ''}'.toLowerCase().contains(query));
        }).toList()..sort(
          (a, b) => DateTime.parse(
            '${b['createdAt']}',
          ).compareTo(DateTime.parse('${a['createdAt']}')),
        );
    final groups = List.generate(
      3,
      (i) => orders.where((order) => _lane(order) == i).toList(),
    );
    final completed = orders.where((order) => _lane(order) == 3).toList();
    final now = DateTime.now();
    final partners = source == 'Tümü' ? onlinePartners.keys : [source];
    final canSync = integration.credentials?.valid == true &&
        TrendyolGoReadonly.liveSyncEnabled;
    final tgoConnected = integration.status.startsWith('Bağlı ·');
    Widget partnerPill(String partner) {
      final isTgo = partner == 'Trendyol Go';
      final statusText = isTgo ? integration.status : 'Bağlı değil';
      final ok = isTgo && tgoConnected;
      final warn = isTgo && canSync && !tgoConnected;
      final tone = ok
          ? NohutBrand.success
          : warn ? NohutBrand.warning : NohutBrand.faint;
      return Tooltip(
        message: '$partner panelini aç',
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => openExternalPage(context, onlinePartners[partner]!.url),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: tone.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8, height: 8,
                  decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
                ),
                const SizedBox(width: 7),
                Text('$partner · $statusText',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 12,
                    color: NohutBrand.ink)),
                const SizedBox(width: 5),
                const Icon(Icons.open_in_new, size: 13, color: NohutBrand.muted),
              ],
            ),
          ),
        ),
      );
    }

    Widget chip({
      required String label,
      required bool selected,
      required VoidCallback onTap,
      IconData? icon,
    }) {
      return NohutChip(label: label, selected: selected, onTap: onTap, icon: icon);
    }

    final search = TextField(
      key: ValueKey(history),
      decoration: InputDecoration(
        isDense: true,
        hintText: statementSources.contains(source) ? 'Sipariş no veya ürün ara' : 'Sipariş no veya kod ara',
        prefixIcon: const Icon(Icons.search, size: 20),
      ),
      onChanged: (value) =>
          setState(() => query = value.trim().toLowerCase()),
    );

    final db = widget.statementState ?? const <String, dynamic>{};
    final waitingReturns = waitingTgoReturns(db).length;
    final hasReturns = source == 'Tümü' || source == 'Trendyol Go';
    if (returnsView && !hasReturns) returnsView = false;
    final returned = tgoReturnedCents(db);
    final returns = !returnsView ? <Json>[] : [
      for (final r in tgoReturns(db))
        if (query.isEmpty || '${r['orderNumber']}'.toLowerCase().contains(query)) r,
    ]..sort((a, b) {
      final open = (tgoReturnState(a) == 'waiting' ? 0 : 1) - (tgoReturnState(b) == 'waiting' ? 0 : 1);
      return open != 0 ? open : '${b['createdAt']}'.compareTo('${a['createdAt']}');
    });
    final liveView = !statementSources.contains(source) || orders.isNotEmpty || widget.statementState == null;
    final summary = returnsView || history || !liveView ? null : _Summary(
            counts: [for (final g in groups) g.length],
            late: [for (final g in groups) g.where((o) => tgoOrderLate(o, now)).length],
            revenueCents: orders
                .where((o) => !const ['Cancelled', 'UnSupplied'].contains(o['status']))
                .fold<int>(0, (sum, o) => sum + (tgoSaleCents(o, returned) ?? 0)),
            orderCount: orders
                .where((o) => !const ['Cancelled', 'UnSupplied'].contains(o['status']))
                .length,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NohutBar(kicker: 'Online siparişler', title: 'Sipariş Merkezi',
          subtitle: 'Tüm platformlar tek ekranda. Bağlantısı olmayan platform otomatik sipariş göndermez.',
          actions: [
            for (final partner in partners) partnerPill(partner),
            if (partners.contains('Trendyol Go'))
              integration.syncing
                  ? const Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : IconButton(
                      tooltip: 'Trendyol Go siparişlerini yenile',
                      onPressed: canSync ? integration.sync : null,
                      icon: const Icon(Icons.refresh, size: 20),
                      visualDensity: VisualDensity.compact,
                    ),
          ]),
        const SizedBox(height: 14),
        if (summary != null) ...[summary, const SizedBox(height: 14)],
        Container(
          decoration: nohutCard(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(builder: (context, box) {
                  final filters = Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final (value, label) in [(false, 'Bugün'), (true, 'Geçmiş')])
                        chip(
                          label: label,
                          icon: value ? Icons.history : Icons.today,
                          selected: !returnsView && history == value,
                          onTap: () => setState(() { returnsView = false; history = value; query = ''; }),
                        ),
                      if (hasReturns)
                        chip(
                          label: waitingReturns > 0 ? 'İadeler ($waitingReturns)' : 'İadeler',
                          icon: Icons.assignment_return_outlined,
                          selected: returnsView,
                          onTap: () => setState(() { returnsView = true; history = false; query = ''; }),
                        ),
                      Container(width: 1, height: 22,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        color: NohutBrand.line),
                      for (final key in ['Tümü', ...onlinePartners.keys])
                        chip(
                          label: onlinePartners[key]?.label ?? key,
                          selected: source == key,
                          onTap: () => setState(() => source = key),
                        ),
                    ],
                  );
                  if (box.maxWidth < 900) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [filters, const SizedBox(height: 10), search],
                    );
                  }
                  return Row(children: [
                    Expanded(child: filters),
                    const SizedBox(width: 12),
                    SizedBox(width: 260, child: search),
                  ]);
                }),
                if (history) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _pickDate,
                        icon: const Icon(Icons.calendar_today_outlined, size: 17),
                        label: Text(selectedDay ?? 'Tarih seç'),
                      ),
                      if (selectedDay != null)
                        TextButton(
                          onPressed: () => setState(() => selectedDay = null),
                          child: const Text('Tüm tarihler'),
                        ),
                      DropdownButton<String>(
                        value: status,
                        items: [
                          for (final (value, label) in const [
                            ('', 'Tüm durumlar'),
                            ('Created', 'Yeni'),
                            ('Picking', 'Hazırlanıyor'),
                            ('Invoiced', 'Hazır'),
                            ('Shipped', 'Yolda'),
                            ('Delivered', 'Teslim edildi'),
                            ('Cancelled', 'İptal'),
                            ('UnSupplied', 'Karşılanamadı'),
                          ])
                            DropdownMenuItem(value: value, child: Text(label)),
                        ],
                        onChanged: (value) => setState(() => status = value ?? ''),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        if (integration.error.isNotEmpty && partners.contains('Trendyol Go'))
          Padding(padding: const EdgeInsets.only(top: 10), child: NohutNote(integration.error, tone: NoticeTone.danger)),
        const SizedBox(height: 14),
        if (!returnsView && !history && hasReturns)
          TgoReturnAlert(state: db, now: now, onOpen: () => setState(() { returnsView = true; query = ''; })),
        if (returnsView) ...[
          if (integration.returnsError.isNotEmpty)
            Padding(padding: const EdgeInsets.only(bottom: 12),
              child: NohutNote(integration.returnsError, title: 'İadeler okunamadı', tone: NoticeTone.danger)),
          if (returns.isEmpty)
            const NohutEmpty('İade talebi yok.', icon: Icons.assignment_return_outlined,
              text: 'Son 30 günün Trendyol Go iadeleri burada görünür. Yemeksepeti ve Migros iadeleri henüz gelmez.')
          else TgoReturnCards(returns: returns, state: db, now: now, integration: integration, onOpenOrder: _openOrder),
        ],
        // Partner-panel reports (CSV) imported on Windows: the only order
        // history these platforms have here, since they send no live orders.
        if (!returnsView && statementSources.contains(source) && widget.statementState != null) ...[
          ImportedStatementArchive(source: source,
            state: widget.statementState!,
            businessDay: widget.businessDay, history: history,
            selectedDay: selectedDay, query: query, status: status,
            onEdit: widget.onEditStatement),
          const SizedBox(height: 14),
        ],
        if (liveView && !returnsView) ...[
        if (history)
          _HistoryList(orders: orders, returned: returned, onOpen: _openOrder)
        else ...[
          LayoutBuilder(
            builder: (context, constraints) {
              Widget lane(int i) => _Lane(
                index: i,
                orders: groups[i],
                card: (order) => TgoOrderCard(
                  order: order,
                  now: now,
                  onReprint: () => widget.onReprint(order),
                  canWrite: integration.canWrite && !integration.writing,
                  onAction: _applyAction,
                ),
              );
              if (constraints.maxWidth < 830) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(height: 12),
                      lane(i),
                    ],
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: lane(i)),
                  ],
                ],
              );
            },
          ),
          if (completed.isNotEmpty) ...[
            const SizedBox(height: 16),
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: ExpansionTile(
                leading: const Icon(Icons.task_alt, color: NohutBrand.green),
                title: Text('Bugün · Tamamlanan ve iptal edilenler (${completed.length})',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Ayrıntı için satıra tıklayın'),
                childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                children: [
                  for (final order in completed)
                    _OrderRow(order: order, returned: returned, onTap: () => _openOrder(order)),
                ],
              ),
            ),
          ],
        ],
        ],
      ],
    );
  }

  void _openOrder(Json order) => showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(6),
          child: TgoOrderCard(order: order,
            returnedCents: tgoReturnedCents(widget.statementState ?? const {})[tgoOrderKey(order)] ?? 0),
        ),
      ),
    ),
  );

  static String provider(Json order) => '${order['source'] ?? 'Trendyol Go'}';

  static int _lane(Json order) => switch (order['status']) {
    'Created' => 0,
    'Picking' => 1,
    'Invoiced' => 2,
    _ => 3,
  };
}



const _laneMeta = [
  ('Yeni', 'Onay bekliyor', Icons.notifications_active_outlined, NohutBrand.info),
  ('Hazırlanıyor', 'Mutfakta', Icons.restaurant_outlined, NohutBrand.warning),
  ('Hazır', 'Kurye bekliyor', Icons.shopping_bag_outlined, NohutBrand.success),
];

class _Summary extends StatelessWidget {
  const _Summary({
    required this.counts,
    required this.late,
    required this.revenueCents,
    required this.orderCount,
  });
  final List<int> counts, late;
  final int revenueCents, orderCount;

  @override
  Widget build(BuildContext context) {
    return NohutFigures([
      for (var i = 0; i < 3; i++)
        NohutFigure(
          icon: _laneMeta[i].$3,
          color: late[i] > 0 ? NohutBrand.danger : i == 0 && counts[i] > 0 ? _laneMeta[i].$4 : null,
          label: _laneMeta[i].$1,
          value: '${counts[i]}',
          foot: late[i] > 0 ? '${late[i]} gecikmede' : _laneMeta[i].$2,
          alert: (i == 0 && counts[i] > 0) || late[i] > 0,
        ),
      NohutFigure(icon: Icons.payments_outlined, label: 'Bugün', value: formatTry(revenueCents),
        foot: '$orderCount sipariş'),
    ]);
  }
}

class _Lane extends StatelessWidget {
  const _Lane({required this.index, required this.orders, required this.card});
  final int index;
  final List<Json> orders;
  final Widget Function(Json order) card;

  @override
  Widget build(BuildContext context) {
    final (title, subtitle, icon, color) = _laneMeta[index];
    return Container(
      decoration: BoxDecoration(
        color: NohutBrand.fill,
        borderRadius: BorderRadius.circular(14),
        border: Border(top: BorderSide(color: color, width: 4)),
      ),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: title, style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800)),
                      TextSpan(text: '  · $subtitle', style: const TextStyle(
                        fontSize: 12.5, color: NohutBrand.muted)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  constraints: const BoxConstraints(minWidth: 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: orders.isEmpty ? Colors.white : color,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text('${orders.length}', textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13,
                      color: orders.isEmpty ? NohutBrand.muted : Colors.white)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (orders.isEmpty)
            const NohutEmpty('Bu aşamada sipariş yok', compact: true),
          for (final (i, order) in orders.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            card(order),
          ],
        ],
      ),
    );
  }
}

/// One compact line per closed order; tapping opens the full card.
class _OrderRow extends StatelessWidget {
  const _OrderRow({required this.order, required this.returned, required this.onTap});
  final Json order;
  final Map<String, int> returned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (label, fg, bg) = tgoStatusStyle('${order['status'] ?? ''}');
    final items = asMaps(order['lines'])
        .map((l) => '${l['qty']}× ${l['name']}')
        .join(', ');
    final stamp = istanbulStamp(order['createdAt']);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            SizedBox(
              width: 132,
              child: Text(stamp, style: const TextStyle(
                fontSize: 12.5, color: NohutBrand.muted)),
            ),
            SizedBox(
              width: 72,
              child: Text('#${displayOrderNumber(order)}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(items.isEmpty ? '—' : items,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text('${order['source'] ?? 'Trendyol Go'} · '
                      'Platform no: ${order['orderNumber']}',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12, color: NohutBrand.muted)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(formatTry(tgoSaleCents(order, returned) ?? 0),
                style: const TextStyle(fontWeight: FontWeight.w700)),
              if ((returned[tgoOrderKey(order)] ?? 0) > 0)
                Text('${formatTry(returned[tgoOrderKey(order)]!)} iade',
                  style: const TextStyle(fontSize: 12, color: NohutBrand.danger, fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(width: 10),
            Container(
              width: 104,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: bg, borderRadius: BorderRadius.circular(14)),
              child: Text(label, style: TextStyle(
                color: fg, fontWeight: FontWeight.w700, fontSize: 12)),
            ),
            const Icon(Icons.chevron_right, color: NohutBrand.muted),
          ],
        ),
      ),
    );
  }
}

class _HistoryList extends StatelessWidget {
  const _HistoryList({required this.orders, required this.returned, required this.onOpen});
  final List<Json> orders;
  final Map<String, int> returned;
  final void Function(Json order) onOpen;

  @override
  Widget build(BuildContext context) {
    if (orders.isEmpty) {
      return const NohutEmpty('Bu filtrelere uyan sipariş yok.',
        text: 'Başka bir platform, tarih veya durum seçin.');
    }
    final valid = orders.where(
      (o) => !const ['Cancelled', 'UnSupplied'].contains(o['status']));
    final total = valid.fold<int>(
      0, (sum, o) => sum + (tgoSaleCents(o, returned) ?? 0));
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Text(
                '${orders.length} sipariş · ${valid.length} geçerli · '
                'Toplam ${formatTry(total)}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            for (final (i, order) in orders.indexed) ...[
              if (i > 0) const Divider(height: 1),
              _OrderRow(order: order, returned: returned, onTap: () => onOpen(order)),
            ],
          ],
        ),
      ),
    );
  }
}
