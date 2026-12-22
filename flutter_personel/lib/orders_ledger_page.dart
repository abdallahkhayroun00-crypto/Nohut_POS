/// Tüm Siparişler (owner 2026-12-22, like the Windows POS): every order of a
/// month with its channel, brüt, platform cut and net.
library;

import 'package:flutter/material.dart';

import 'cloud_link.dart';
import 'cloud_overview.dart' show CloudOverview;
import 'pos_api.dart' show money, rows;
import 'style.dart';
import 'work_page.dart' show WorkFormat;

const _channels = {'masa': 'Masa', 'gel_al': 'Gel-Al', 'trendyol': 'Trendyol Go', 'yemeksepeti': 'Yemeksepeti', 'migros': 'Migros Yemek'};

/// One row; [counted] cents follow Genel Bakış: what was paid for Masa and
/// Gel-Al, the whole amount for a delivered platform order.
class LedgerRow {
  LedgerRow(Json o)
      : id = '${o['id']}', channel = _channels['${o['channel']}'] ?? '${o['channel']}', day = '${o['day']}',
        time = '${o['time'] ?? ''}', number = o['number'], table = o['table'], items = '${o['items'] ?? ''}',
        cancelled = o['cancelled'] == true, gross = _n(o['grossCents']) ?? 0, paid = _n(o['paidCents']),
        cut = o['cut'] is num ? (o['cut'] as num).toDouble() : null;
  static int? _n(Object? v) => v is num ? v.toInt() : null;
  final String id, channel, day, time, items;
  final Object? number, table;
  final bool cancelled;
  final int gross;
  final int? paid;
  final double? cut;
  bool get local => channel == 'Masa' || channel == 'Gel-Al';
  int get counted => cancelled ? 0 : local ? (paid ?? 0) : gross;
  int get unpaid => cancelled || !local ? 0 : (gross - (paid ?? 0)).clamp(0, gross);
  int? get fee => cancelled || local ? 0 : cut == null ? null : (gross * cut!).round();
  int? get net => fee == null ? null : counted - fee!;
}

class OrdersLedger extends StatefulWidget {
  const OrdersLedger({super.key, required this.link, required this.day});
  final CloudLink? link;
  final String day;
  @override
  State<OrdersLedger> createState() => _OrdersLedgerState();
}

class _OrdersLedgerState extends State<OrdersLedger> {
  static const _months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
  late DateTime month = DateTime.utc(int.parse(widget.day.substring(0, 4)), int.parse(widget.day.substring(5, 7)));
  List<LedgerRow>? orders;
  String? error, channel;
  int shown = 60;

  @override
  void initState() { super.initState(); _load(); }

  bool get _current => widget.day.startsWith(WorkFormat.iso(month).substring(0, 7));

  Future<void> _load() async {
    final link = widget.link, asked = month;
    setState(() { orders = null; error = null; shown = 60; });
    if (link == null) return setState(() => error = 'Bu liste bulut uygulamasında açılır.');
    try {
      final r = await link.read('nohut_owner_orders_view', {'p_from': WorkFormat.iso(month),
        'p_to': _current ? widget.day : WorkFormat.iso(DateTime.utc(month.year, month.month + 1, 0))});
      if (!mounted || asked != month) return;
      setState(() {
        if (r['status'] == 'ok') { orders = [for (final o in rows(r['orders'])) LedgerRow(o)]; }
        else { error = r['status'] == 'forbidden' ? 'Bu bölüm için yetkiniz yok.' : 'Siparişler alınamadı.'; }
      });
    } catch (_) {
      if (mounted && asked == month) setState(() => error = 'Siparişler alınamadı. Bağlantınızı kontrol edin.');
    }
  }

  void _go(int n) { month = DateTime.utc(month.year, month.month + n); _load(); }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final all = orders ?? const <LedgerRow>[];
    final list = channel == null ? all : all.where((o) => o.channel == channel).toList();
    final live = list.where((o) => !o.cancelled).toList();
    final gross = live.fold(0, (n, o) => n + o.counted), unpaid = live.fold(0, (n, o) => n + o.unpaid);
    final known = live.every((o) => o.fee != null);
    final fee = live.fold(0, (n, o) => n + (o.fee ?? 0));
    Widget sum(String label, String value, String key, Color color) => Expanded(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: Color(0xffBFD6C8), fontSize: 12.5, fontWeight: FontWeight.w700)),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, key: ValueKey(key),
            style: TextStyle(color: color, fontSize: 21, fontWeight: FontWeight.w900))),
      ]));
    String? last;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(child: Row(children: [
        IconButton(key: const ValueKey('ledger-prev'), tooltip: 'Önceki ay', onPressed: () => _go(-1), icon: const Icon(Icons.chevron_left)),
        Expanded(child: Text('${_months[month.month - 1]} ${month.year}', key: const ValueKey('ledger-month'),
            textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
        IconButton(key: const ValueKey('ledger-next'), tooltip: 'Sonraki ay', onPressed: _current ? null : () => _go(1), icon: const Icon(Icons.chevron_right)),
      ])),
      const SizedBox(height: 10),
      if (error != null) Card(child: NohutEmpty(icon: Icons.receipt_long_outlined, message: error!, action: 'Tekrar dene', onAction: _load))
      else if (orders == null) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
      else ...[
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: NohutStyle.green, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              sum('Brüt', money(gross), 'ledger-gross', Colors.white), const SizedBox(width: 10),
              sum('Kesinti', known ? money(fee) : '—', 'ledger-fee', Colors.white), const SizedBox(width: 10),
              sum('Net · tahmini', known ? money(gross - fee) : '—', 'ledger-net', const Color(0xffE2C47E)),
            ]),
            const SizedBox(height: 8),
            Text(['${live.length} sipariş', if (list.length > live.length) '${list.length - live.length} iptal',
              if (unpaid > 0) 'ödenmemiş ${money(unpaid)}'].join(' · '), key: const ValueKey('ledger-count'),
              style: const TextStyle(color: Color(0xffBFD6C8), fontWeight: FontWeight.w600)),
          ])),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final c in <String?>[null, ..._channels.values])
            if (c == null || all.any((o) => o.channel == c)) ChoiceChip(
              key: ValueKey('ledger-channel-${c ?? 'all'}'), showCheckmark: false, selected: channel == c,
              avatar: c == null ? null : CircleAvatar(radius: 5, backgroundColor: CloudOverview.channelColors[c]),
              label: Text('${c ?? 'Tümü'} · ${c == null ? all.length : all.where((o) => o.channel == c).length}'),
              onSelected: (_) => setState(() { channel = c; shown = 60; })),
        ]),
        const SizedBox(height: 6),
        if (list.isEmpty) const Card(child: NohutEmpty(icon: Icons.receipt_long_outlined, message: 'Bu ay sipariş yok.')),
        for (final o in list.take(shown)) ...[
          if (last != (last = o.day)) Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
              child: Text(WorkFormat.day(o.day), style: TextStyle(color: nc.muted, fontWeight: FontWeight.w700))),
          _row(o),
        ],
        if (list.length > shown) TextButton(key: const ValueKey('ledger-more'), onPressed: () => setState(() => shown += 100),
            child: Text('${list.length - shown} sipariş daha')),
        const SizedBox(height: 8),
        Text('Masa ve Gel-Al ödenen tutarla sayılır. Online kesinti yüzdesi Nohut POS ayarından gelir; Net tahminidir.',
            style: TextStyle(color: nc.muted, fontSize: 12.5)),
      ],
    ]);
  }

  Widget _row(LedgerRow o) {
    final nc = context.nohut, faded = o.cancelled ? nc.muted : nc.ink;
    final color = CloudOverview.channelColors[o.channel] ?? nc.heading;
    final table = '${o.table ?? ''}';
    final name = o.channel == 'Masa' ? (table.startsWith('Masa') ? table : 'Masa $table') : '${o.channel}${o.number == null ? '' : ' #${o.number}'}';
    return Card(key: ValueKey('ledger-${o.id}'), clipBehavior: Clip.antiAlias, margin: const EdgeInsets.only(bottom: 6),
      child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(width: 5, color: o.cancelled ? nc.outline : color),
        Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 10), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: TextStyle(fontWeight: FontWeight.w700, color: faded)),
            Text([o.time, if (o.cancelled) 'İptal' else if (o.unpaid > 0) 'Ödenmemiş ${money(o.unpaid)}'].where((x) => x.isNotEmpty).join(' · '),
                style: TextStyle(color: o.unpaid > 0 ? nc.danger : nc.muted, fontSize: 12.5)),
            if (o.items.isNotEmpty) Text(o.items, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: nc.muted, fontSize: 12.5)),
          ])),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(money(o.gross), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: faded,
                decoration: o.cancelled ? TextDecoration.lineThrough : null)),
            if (!o.local && !o.cancelled) Text(o.cut == null ? 'kesinti —' : '−%${(o.cut! * 100).toStringAsFixed(1).replaceAll('.', ',')} · Net ${money(o.net!)}',
                style: TextStyle(color: nc.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ]),
        ]))),
      ])));
  }
}
