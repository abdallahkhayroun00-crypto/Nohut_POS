// Tüm Siparişler section (owner 2026-12-21): every order of a period with
// channel colours, brüt / kesinti % / net, details and a branded PDF.
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:nohut_core/report_period.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'finance_pdf.dart' show generateOrderLedgerPdf;
import 'order_ledger.dart';
import 'pos_logic.dart';
import 'notice.dart';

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
  const OrderLedgerPage({super.key, required this.state, this.now, this.savePdf, this.onDeleteOrder});
  final Json state;
  final DateTime? now;
  /// Authoritative Windows POS only; handles confirmation and audited deletion.
  final ValueChanged<int>? onDeleteOrder;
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
      ScaffoldMessenger.of(context).showSnackBar(noticeBar(e.message, tone: NoticeTone.danger));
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
          ScaffoldMessenger.of(context).showSnackBar(noticeBar('PDF kaydedildi: $path'));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(noticeBar('PDF oluşturulamadı: $e', tone: NoticeTone.danger));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _details(LedgerOrder r) async {
    final remove = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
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
    actions: [
      if (r.localOrderId != null && widget.onDeleteOrder != null)
        TextButton.icon(key: const ValueKey('ledger-delete-order'),
          style: TextButton.styleFrom(foregroundColor: NohutBrand.danger),
          onPressed: () => Navigator.pop(ctx, true),
          icon: const Icon(Icons.delete_outline), label: const Text('Siparişi Sil')),
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Kapat')),
    ],
  ));
    if (remove == true && mounted && r.localOrderId != null) {
      widget.onDeleteOrder?.call(r.localOrderId!);
    }
  }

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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      NohutBar(kicker: 'Sipariş defteri', titleKey: const ValueKey('ledger-range'),
        title: '${period.from.substring(8)}.${period.from.substring(5, 7)} – ${period.to.substring(8)}.${period.to.substring(5, 7)}.${period.to.substring(0, 4)}',
        primary: FilledButton.icon(key: const ValueKey('ledger-pdf'), onPressed: busy ? null : _pdf,
          icon: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.picture_as_pdf_outlined),
          label: const Text('PDF Raporu İndir'))),
      const SizedBox(height: 14),
      NohutFigures([
        NohutFigure(label: 'Sipariş', value: '${sum.orders}', foot: '${sum.cancelled} iptal (sayılmaz)',
          icon: Icons.receipt_long_outlined, valueKey: const ValueKey('ledger-count')),
        NohutFigure(label: 'Brüt', value: formatTry(sum.grossCents), foot: 'Sipariş tutarları',
          icon: Icons.payments_outlined, valueKey: const ValueKey('ledger-gross')),
        NohutFigure(label: 'Kesinti', value: sum.feeKnown ? formatTry(sum.feeCents) : 'Eksik oran',
          foot: 'Platform komisyonu (tahmini)', icon: Icons.percent, color: NohutBrand.danger),
        NohutFigure(label: 'Net', value: formatTry(sum.netCents), foot: 'Brüt − kesinti',
          icon: Icons.account_balance_wallet_outlined, valueKey: const ValueKey('ledger-net')),
      ]),
      const SizedBox(height: 14),
      NohutFilters(rows: [
        ('Dönem', [
          for (final p in const ['Bugün', 'Son 7 Gün', 'Bu Ay', 'Geçen Ay', 'Bu Yıl'])
            NohutChip(key: ValueKey('ledger-preset-$p'), label: p, selected: preset == p,
              onTap: () => setState(() { preset = p; period = ReportPeriod.preset(p, now: _today); })),
          NohutChip(key: const ValueKey('ledger-custom'), label: 'Takvimden Seç', icon: Icons.date_range_outlined,
            selected: preset == 'Özel Tarih', onTap: _pickCustom),
        ]),
        ('Kaynak', [
          NohutChip(key: const ValueKey('ledger-channel-Tümü'), label: 'Tüm kaynaklar',
            count: '${LedgerSummary(all).orders}', selected: channel == 'Tümü',
            onTap: () => setState(() => channel = 'Tümü')),
          for (final c in ledgerChannels)
            NohutChip(key: ValueKey('ledger-channel-$c'), label: c, dot: ledgerChannelColors[c],
              count: '${per[c]!.orders} · ${formatTry(per[c]!.grossCents)}', selected: channel == c,
              onTap: () => setState(() => channel = c)),
        ]),
        ('Ara', [
          SizedBox(width: 380, child: TextField(key: const ValueKey('ledger-search'),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), isDense: true,
              hintText: 'Sipariş no, ürün, masa, personel, durum…'),
            onChanged: (v) => setState(() => query = v))),
          NohutChip(key: const ValueKey('ledger-only-counted'), label: 'İptalleri gizle',
            selected: onlyCounted, onTap: () => setState(() => onlyCounted = !onlyCounted)),
        ]),
      ]),
      const SizedBox(height: 10),
      Container(
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: NohutBrand.line)),
        child: Column(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: const BoxDecoration(color: NohutBrand.fill,
              borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
            child: const Row(children: [
              SizedBox(width: 92, child: Text('TARİH', style: Ledger.caps)),
              SizedBox(width: 130, child: Text('KANAL', style: Ledger.caps)),
              SizedBox(width: 90, child: Text('NO', style: Ledger.caps)),
              Expanded(child: Text('DETAY', style: Ledger.caps)),
              SizedBox(width: 110, child: Text('DURUM', style: Ledger.caps)),
              SizedBox(width: 96, child: Text('BRÜT', style: Ledger.caps, textAlign: TextAlign.right)),
              SizedBox(width: 64, child: Text('KESİNTİ', style: Ledger.caps, textAlign: TextAlign.right)),
              SizedBox(width: 100, child: Text('NET', style: Ledger.caps, textAlign: TextAlign.right)),
            ]),
          ),
          if (rows.isEmpty)
            const NohutEmpty('Bu dönemde sipariş yok.', card: false,
              text: 'Başka bir dönem veya kaynak seçin.')
          else
            for (final (i, r) in rows.indexed) InkWell(
              key: ValueKey('ledger-row-$i'),
              onTap: () => _details(r),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: i.isOdd ? NohutBrand.fill : Colors.white,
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
    final c = !r.counted ? NohutBrand.danger
        : r.status == 'Ödenmedi' || r.status == 'Kısmen ödendi' ? NohutBrand.warning
        : NohutBrand.success;
    return Align(alignment: Alignment.centerLeft, child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: .1), borderRadius: BorderRadius.circular(6)),
      child: Text(r.status, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c))));
  }
}

