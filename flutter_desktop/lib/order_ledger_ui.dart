// Tüm Siparişler section (owner 2026-12-21): every order of a period with
// channel colours, brüt / kesinti % / net, details and a branded PDF.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:nohut_core/report_period.dart';

import 'brand.dart';
import 'finance_pdf.dart' show generateOrderLedgerPdf;
import 'order_ledger.dart';
import 'pos_logic.dart';

const ledgerChannelColors = <String, Color>{
  'Masa': Color(0xff184C3A),
  'Gel-Al': Color(0xff4D7C6D),
  'Trendyol Go': Color(0xffF27A1A),
  'Yemeksepeti': Color(0xffE91E63),
  'Migros Yemek': Color(0xffEF642B),
};

const _channelIcons = <String, IconData>{
  'Masa': Icons.table_restaurant_outlined,
  'Gel-Al': Icons.shopping_bag_outlined,
  'Trendyol Go': Icons.delivery_dining_outlined,
  'Yemeksepeti': Icons.restaurant_menu_outlined,
  'Migros Yemek': Icons.storefront_outlined,
};

String _pct(double? v) => v == null ? '—' : '%${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)}';

class OrderLedgerPage extends StatefulWidget {
  const OrderLedgerPage({super.key, required this.state, this.now, this.savePdf});
  final Json state;
  final DateTime? now;
  /// Test seam: receives the PDF bytes instead of the save dialog.
  final Future<void> Function(List<int> bytes, String name)? savePdf;

  @override
  State<OrderLedgerPage> createState() => _OrderLedgerPageState();
}

class _OrderLedgerPageState extends State<OrderLedgerPage> {
  String preset = 'Bu Ay';
  late ReportPeriod period = ReportPeriod.preset(preset, now: _today);
  String channel = 'Tümü';
  String query = '';
  bool onlyCounted = false;
  bool busy = false;

  DateTime get _today => (widget.now ?? DateTime.now()).toUtc().add(const Duration(hours: 3));

  Future<void> _pickCustom() async {
    final range = await showDateRangePicker(context: context,
      firstDate: DateTime(2024), lastDate: DateTime(_today.year, _today.month, _today.day),
      initialDateRange: DateTimeRange(start: ReportPeriod.parse(period.from), end: ReportPeriod.parse(period.to)));
    if (range == null || !mounted) return;
    final p = ReportPeriod(ReportPeriod.day(range.start), ReportPeriod.day(range.end));
    try {
      p.validate();
      setState(() { preset = 'Özel Tarih'; period = p; });
    } on FormatException catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _pdf() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final name = 'Nohut_Siparisler_${period.from}_${period.to}${channel == 'Tümü' ? '' : '_${channel.replaceAll(' ', '')}'}.pdf';
      final bytes = await generateOrderLedgerPdf(widget.state, period, channel: channel);
      if (widget.savePdf != null) {
        await widget.savePdf!(bytes, name);
      } else {
        final location = await getSaveLocation(suggestedName: name,
          acceptedTypeGroups: const [XTypeGroup(label: 'PDF', extensions: ['pdf'])]);
        if (location == null) return;
        var path = location.path;
        if (!path.toLowerCase().endsWith('.pdf')) path += '.pdf';
        await File(path).writeAsBytes(bytes, flush: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF kaydedildi: $path')));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF oluşturulamadı: $e')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _details(LedgerOrder r) => showDialog<void>(context: context, builder: (ctx) => AlertDialog(
    title: Row(children: [
      _ChannelBadge(r.channel),
      const SizedBox(width: 10),
      Expanded(child: Text('Sipariş ${r.number}', style: const TextStyle(fontFamily: NohutBrand.headingFont))),
    ]),
    content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (k, v) in [
          ('Tarih', '${r.day.substring(8)}.${r.day.substring(5, 7)}.${r.day.substring(0, 4)} · ${r.time}'),
          ('Durum', r.status),
          if (r.table != null) ('Masa', r.table!),
          if (r.reservation != null) ('Rezervasyon', r.reservation!),
          if (r.staff != null) ('Personel', r.staff!),
          if (r.note != null) ('Not', r.note!),
          ('Kaynak', r.source),
          if (r.orderCount != 1) ('Sipariş adedi', '${r.orderCount}'),
          ('Brüt', formatTry(r.grossCents)),
          if (r.paidCents != null) ('Tahsil edilen', formatTry(r.paidCents!)),
          ('Kesinti', r.feeCents == null ? 'Oran belirlenmedi' : '${_pct(r.feePercent)} · ${formatTry(r.feeCents!)}'),
          ('Net', r.netCents == null ? '—' : formatTry(r.netCents!)),
        ]) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
          SizedBox(width: 120, child: Text(k, style: const TextStyle(color: NohutBrand.muted))),
          Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w700))),
        ])),
        if (r.items.isNotEmpty) ...[
          const Divider(height: 20),
          const Text('Ürünler', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          for (final i in r.items) Text('• $i'),
        ],
      ])),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Kapat'))],
  ));

  @override
  Widget build(BuildContext context) {
    final all = orderLedger(widget.state, period);
    final q = query.trim().toLowerCase();
    final rows = all.where((r) => (channel == 'Tümü' || r.channel == channel) &&
        (!onlyCounted || r.counted) &&
        (q.isEmpty || [r.number, r.status, r.table ?? '', r.staff ?? '', r.note ?? '', ...r.items]
            .any((s) => s.toLowerCase().contains(q)))).toList();
    final sum = LedgerSummary(channel == 'Tümü' ? all : all.where((r) => r.channel == channel).toList());
    final per = LedgerSummary(all).byChannel();
    Widget metric(String label, String value, String detail, {Color? color, Key? key}) => Expanded(child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xffE1E7E3))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 12, color: NohutBrand.muted, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(value, key: key, style: TextStyle(fontSize: 22, fontFamily: NohutBrand.headingFont,
          color: color ?? NohutBrand.green)),
        Text(detail, style: const TextStyle(fontSize: 11, color: NohutBrand.muted)),
      ])));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Branded header with period and PDF.
      Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(colors: [NohutBrand.green, Color(0xff1E5A43)])),
        child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Icon(Icons.receipt_long_rounded, color: NohutBrand.gold),
          Text('${period.from.substring(8)}.${period.from.substring(5, 7)} – ${period.to.substring(8)}.${period.to.substring(5, 7)}.${period.to.substring(0, 4)}',
            key: const ValueKey('ledger-range'),
            style: const TextStyle(color: Colors.white, fontFamily: NohutBrand.headingFont, fontSize: 18)),
          for (final p in const ['Bugün', 'Son 7 Gün', 'Bu Ay', 'Geçen Ay', 'Bu Yıl'])
            InkWell(key: ValueKey('ledger-preset-$p'),
              borderRadius: BorderRadius.circular(20),
              onTap: () => setState(() { preset = p; period = ReportPeriod.preset(p, now: _today); }),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(20),
                  color: preset == p ? NohutBrand.gold : Colors.white.withValues(alpha: .08),
                  border: Border.all(color: preset == p ? NohutBrand.gold : Colors.white.withValues(alpha: .3))),
                child: Text(p, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13,
                  color: preset == p ? NohutBrand.green : Colors.white)))),
          OutlinedButton.icon(key: const ValueKey('ledger-custom'), onPressed: _pickCustom,
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white,
              side: BorderSide(color: Colors.white.withValues(alpha: .4))),
            icon: const Icon(Icons.date_range_outlined), label: const Text('Özel tarih')),
          FilledButton.icon(key: const ValueKey('ledger-pdf'), onPressed: busy ? null : _pdf,
            style: FilledButton.styleFrom(backgroundColor: NohutBrand.gold, foregroundColor: NohutBrand.green),
            icon: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.picture_as_pdf_outlined),
            label: const Text('PDF indir')),
        ]),
      ),
      const SizedBox(height: 12),
      Row(children: [
        metric('Sipariş', '${sum.orders}', '${sum.cancelled} iptal (sayılmaz)', key: const ValueKey('ledger-count')),
        const SizedBox(width: 10),
        metric('Brüt', formatTry(sum.grossCents), 'Sipariş tutarları', key: const ValueKey('ledger-gross')),
        const SizedBox(width: 10),
        metric('Kesinti', sum.feeKnown ? formatTry(sum.feeCents) : 'Eksik oran', 'Platform komisyonu (tahmini)',
          color: const Color(0xffB54737)),
        const SizedBox(width: 10),
        metric('Net', formatTry(sum.netCents), 'Brüt − kesinti', key: const ValueKey('ledger-net')),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _FilterChip(label: 'Tümü', count: LedgerSummary(all).orders, color: NohutBrand.green,
          selected: channel == 'Tümü', onTap: () => setState(() => channel = 'Tümü')),
        for (final c in ledgerChannels)
          _FilterChip(label: c, count: per[c]!.orders, color: ledgerChannelColors[c]!,
            amount: per[c]!.grossCents, selected: channel == c,
            onTap: () => setState(() => channel = c)),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: TextField(key: const ValueKey('ledger-search'),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), isDense: true,
            hintText: 'Sipariş no, ürün, masa, personel, durum…', border: OutlineInputBorder()),
          onChanged: (v) => setState(() => query = v))),
        const SizedBox(width: 10),
        FilterChip(key: const ValueKey('ledger-only-counted'), label: const Text('İptalleri gizle'),
          selected: onlyCounted, onSelected: (v) => setState(() => onlyCounted = v)),
      ]),
      const SizedBox(height: 10),
      Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xffE1E7E3))),
        child: Column(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: const BoxDecoration(color: Color(0xffEAF2EC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
            child: const Row(children: [
              SizedBox(width: 92, child: Text('Tarih', style: _head)),
              SizedBox(width: 130, child: Text('Kanal', style: _head)),
              SizedBox(width: 90, child: Text('No', style: _head)),
              Expanded(child: Text('Detay', style: _head)),
              SizedBox(width: 110, child: Text('Durum', style: _head)),
              SizedBox(width: 96, child: Text('Brüt', style: _head, textAlign: TextAlign.right)),
              SizedBox(width: 64, child: Text('Kesinti', style: _head, textAlign: TextAlign.right)),
              SizedBox(width: 100, child: Text('Net', style: _head, textAlign: TextAlign.right)),
            ]),
          ),
          if (rows.isEmpty)
            const Padding(padding: EdgeInsets.all(24),
              child: Text('Bu dönemde sipariş yok.', style: TextStyle(color: NohutBrand.muted)))
          else
            for (final (i, r) in rows.indexed) InkWell(
              key: ValueKey('ledger-row-$i'),
              onTap: () => _details(r),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: i.isOdd ? const Color(0xffFAFBF8) : Colors.white,
                  border: Border(left: BorderSide(color: ledgerChannelColors[r.channel]!, width: 4))),
                child: Row(children: [
                  SizedBox(width: 92, child: Text('${r.day.substring(8)}.${r.day.substring(5, 7)} ${r.time}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                  SizedBox(width: 130, child: Align(alignment: Alignment.centerLeft, child: _ChannelBadge(r.channel))),
                  SizedBox(width: 90, child: Text(r.number, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                  Expanded(child: Text([
                    if (r.table != null) r.table!,
                    if (r.reservation != null) 'Rezervasyon',
                    if (r.items.isNotEmpty) r.items.join(', '),
                    if (r.staff != null && r.staff != 'Atanmamış') r.staff!,
                    if (r.orderCount != 1) '${r.orderCount} sipariş',
                  ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: NohutBrand.ink))),
                  SizedBox(width: 110, child: _StatusPill(r)),
                  SizedBox(width: 96, child: Text(formatTry(r.grossCents), textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                      decoration: r.counted ? null : TextDecoration.lineThrough,
                      color: r.counted ? NohutBrand.ink : NohutBrand.muted))),
                  SizedBox(width: 64, child: Text(r.counted ? _pct(r.feePercent) : '—', textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 12, color: NohutBrand.muted))),
                  SizedBox(width: 100, child: Text(r.netCents == null ? '—' : formatTry(r.netCents!),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: NohutBrand.green))),
                ]),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 8),
      const Text('Sayım Genel Bakış ile aynıdır: Masa / Gel-Al sipariş gününe göre, online siparişler teslim '
        'edildiğinde; Yemeksepeti / Migros aktarılan raporlardan. Kesinti Finans oranlarıyla tahmindir; '
        'rapor neti varsa o kullanılır.', style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
    ]);
  }
}

const _head = TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: NohutBrand.green);

class _ChannelBadge extends StatelessWidget {
  const _ChannelBadge(this.channel);
  final String channel;
  @override
  Widget build(BuildContext context) {
    final c = ledgerChannelColors[channel] ?? NohutBrand.green;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(_channelIcons[channel] ?? Icons.receipt_outlined, size: 14, color: c),
        const SizedBox(width: 4),
        Flexible(child: Text(channel, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c))),
      ]));
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill(this.r);
  final LedgerOrder r;
  @override
  Widget build(BuildContext context) {
    final c = !r.counted ? const Color(0xffB54737)
        : r.status == 'Ödenmedi' || r.status == 'Kısmen ödendi' ? const Color(0xffB7791F)
        : const Color(0xff1F7A52);
    return Align(alignment: Alignment.centerLeft, child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: .1), borderRadius: BorderRadius.circular(6)),
      child: Text(r.status, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c))));
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.count, required this.color,
    required this.selected, required this.onTap, this.amount});
  final String label;
  final int count;
  final int? amount;
  final Color color;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    key: ValueKey('ledger-channel-$label'),
    borderRadius: BorderRadius.circular(12),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12),
        color: selected ? color : Colors.white,
        border: Border.all(color: color.withValues(alpha: selected ? 1 : .35))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: TextStyle(fontWeight: FontWeight.w800, color: selected ? Colors.white : color)),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(10),
            color: selected ? Colors.white.withValues(alpha: .25) : color.withValues(alpha: .12)),
          child: Text('$count', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
            color: selected ? Colors.white : color))),
        if (amount != null) ...[
          const SizedBox(width: 6),
          Text(formatTry(amount!), style: TextStyle(fontSize: 11,
            color: selected ? Colors.white : NohutBrand.muted)),
        ],
      ]),
    ),
  );
}
