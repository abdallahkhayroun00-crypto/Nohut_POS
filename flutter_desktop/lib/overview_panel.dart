import 'package:flutter/material.dart';
import 'package:file_selector/file_selector.dart';

import 'brand.dart';
import 'customer_accounts.dart';
import 'dashboard_sales.dart';
import 'overview_metrics.dart';
import 'platform_net.dart';
import 'imported_yemeksepeti_detail.dart';
import 'pos_logic.dart';

const _channelColors = <String, Color>{
  'Masa': Color(0xff184C3A),
  'Gel-Al': Color(0xff4D7C6D),
  'Trendyol Go': Color(0xffF27A1A),
  'Yemeksepeti': Color(0xffE91E63),
  'Migros Yemek': Color(0xffEF642B),
};

const _border = Color(0xffE1E7E3);
const _up = Color(0xff2E7D4F);
const _down = Color(0xffB3261E);

/// Genel Bakış: today's results compared with earlier days, what needs
/// attention right now, and where the sales come from.
class OverviewPanel extends StatelessWidget {
  const OverviewPanel({
    super.key,
    required this.state,
    required this.businessDay,
    required this.onNavigate,
    this.onlineWarning,
    this.now,
    this.onEdit,
    this.platformPanel,
  });

  final Json state;
  final String businessDay;
  final ValueChanged<String> onNavigate;
  final String? onlineWarning;
  final DateTime? now;
  final Widget? platformPanel;
  final bool Function(void Function(Json state))? onEdit;

  @override
  Widget build(BuildContext context) {
    final clock = now ?? DateTime.now();
    final minute = istanbulMinuteOfDay(clock);
    final today = daySales(state, businessDay);
    final yesterdayDay = shiftDay(businessDay, -1);
    final lastWeekDay = shiftDay(businessDay, -7);
    // Daily declarations have no clock time. Compare recorded daily totals
    // with full historic days, and keep a separate strictly same-clock local
    // comparison that never depends on any platform declaration or rate.
    final yesterday = daySales(state, yesterdayDay);
    final lastWeek = daySales(state, lastWeekDay);
    final localToday = daySales(state, businessDay, untilMinute: minute);
    final localYesterday = daySales(state, yesterdayDay, untilMinute: minute);
    final localLastWeek = daySales(state, lastWeekDay, untilMinute: minute);
    int localNet(DaySales sales) =>
        sales.localRevenueCents - sales.gelAlRefundCents;
    int? completeOrders(DaySales sales) =>
        sales.orderCountComplete ? sales.orders : null;
    int? localBasket(DaySales sales) =>
        sales.localOrders == 0 ? null : sales.localAverageCents;
    final net = today.estimatedNetRevenueCents;
    final netAverage = today.estimatedNetAverageCents;
    String moneyOrUnknown(int? value) => value == null ? '—' : formatTry(value);
    double? netChange(int? current, int? previous) =>
        current == null || previous == null ? null : percentChange(current, previous);
    final collected = dayCollections(state, businessDay);
    final live = liveOperations(state, businessDay);
    final top = topProducts(state, businessDay);
    final peak = peakHour(state, businessDay);
    final accounts = pickupOpenAccounts(state);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionLabel('Günlük Performans'),
        const SizedBox(height: 8),
        _Grid(minTileWidth: 210, equalHeight: true, children: [
          _Kpi(
            icon: Icons.payments_outlined,
            label: 'Bugünkü Net Ciro · Tahmini',
            value: moneyOrUnknown(net),
            yesterday: netChange(net, yesterday.estimatedNetRevenueCents),
            lastWeek: netChange(net, lastWeek.estimatedNetRevenueCents),
            highlight: true,
          ),
          _Kpi(
            icon: Icons.receipt_long_outlined,
            label: 'Sipariş',
            value: today.orderCountComplete ? '${today.orders}' : '—',
            yesterday: netChange(completeOrders(today), completeOrders(yesterday)),
            lastWeek: netChange(completeOrders(today), completeOrders(lastWeek)),
          ),
          _Kpi(
            icon: Icons.shopping_basket_outlined,
            label: 'Net Ortalama Sepet · Tahmini',
            value: moneyOrUnknown(netAverage),
            yesterday: netChange(netAverage, yesterday.estimatedNetAverageCents),
            lastWeek: netChange(netAverage, lastWeek.estimatedNetAverageCents),
          ),
          _Kpi(
            icon: Icons.account_balance_wallet_outlined,
            label: 'Yerel Tahsilat',
            value: formatTry(collected.cashCents + collected.cardCents),
            detail: 'Nakit ${formatTry(collected.cashCents)} · '
                'Kart ${formatTry(collected.cardCents)}'
                '${collected.refundCents > 0 ? ' · İade ${formatTry(collected.refundCents)}' : ''}',
          ),
        ]),
        const SizedBox(height: 6),
        const Text('Tüm kanallar: kayıtlı günlük toplamlar, geçmişin tam günüyle kıyaslanır.',
          style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
        const SizedBox(height: 12),
        _Panel(title: 'Masa + Gel-Al · Aynı saat',
          trailing: const Icon(Icons.schedule_outlined, color: NohutBrand.green, size: 20),
          child: _Grid(minTileWidth: 175, children: [
            _LocalComparison(label: 'Net Ciro', keyLabel: 'Bugünkü Net Ciro · Tahmini',
              value: formatTry(localNet(localToday)),
              yesterday: percentChange(localNet(localToday), localNet(localYesterday)),
              lastWeek: percentChange(localNet(localToday), localNet(localLastWeek))),
            _LocalComparison(label: 'Sipariş', keyLabel: 'Sipariş', value: '${localToday.localOrders}',
              yesterday: percentChange(localToday.localOrders, localYesterday.localOrders),
              lastWeek: percentChange(localToday.localOrders, localLastWeek.localOrders)),
            _LocalComparison(label: 'Ortalama Sepet', keyLabel: 'Net Ortalama Sepet · Tahmini',
              value: moneyOrUnknown(localBasket(localToday)),
              yesterday: netChange(localBasket(localToday), localBasket(localYesterday)),
              lastWeek: netChange(localBasket(localToday), localBasket(localLastWeek))),
          ])),
        const SizedBox(height: 12),
        Row(children: [
          const Expanded(child: _SectionLabel('Online Platformlar · Günlük Ciro')),
          if (onEdit != null)
            TextButton.icon(
              key: const ValueKey('import-yemeksepeti'),
              icon: const Icon(Icons.upload_file_outlined, size: 18),
              label: const Text('Yemeksepeti CSV Aktar'),
              onPressed: () => showDialog<void>(context: context,
                builder: (_) => _YemeksepetiImportDialog(state: state, onEdit: onEdit!)),
            ),
        ]),
        const SizedBox(height: 8),
        _Grid(minTileWidth: 240, equalHeight: true, children: [
          for (final p in today.deliveryEstimates)
            _PlatformSalesCard(
              current: p,
              yesterday: yesterday.deliveryEstimates.firstWhere((v) => v.source == p.source),
              lastWeek: lastWeek.deliveryEstimates.firstWhere((v) => v.source == p.source),
            ),
        ]),
        if (manualDailyPlatformSale(state, 'Yemeksepeti', businessDay)?['voided'] != true &&
            today.deliveryEstimates.any((p) => p.source == 'Yemeksepeti' && p.reportedNetCents != null)) ...[
          const SizedBox(height: 8),
          _ImportedYemeksepetiOrders(
            day: businessDay, onEdit: onEdit,
            updatedAt: manualDailyPlatformSale(state, 'Yemeksepeti', businessDay)?['updatedAt'] as String?,
            rows: asMaps(manualDailyPlatformSale(state, 'Yemeksepeti', businessDay)?['importedOrders'])),
        ],
        const SizedBox(height: 12),
        if (onlineWarning != null) ...[
          _Notice(text: onlineWarning!),
          const SizedBox(height: 12),
        ],
        const _SectionLabel('Şu An'),
        const SizedBox(height: 8),
        _Grid(minTileWidth: 260, children: [
          _Live(
            icon: Icons.table_restaurant_outlined,
            label: 'Açık Masa',
            value: '${live.openTables} / 5',
            detail: live.openTables == 0
                ? 'Tüm masalar boş'
                : '${formatTry(live.openTableCents)} hesap',
            onTap: () => onNavigate('tables'),
          ),
          _Live(
            icon: Icons.shopping_bag_outlined,
            label: 'Bekleyen Gel-Al',
            value: '${live.openPickups}',
            detail: 'Kapanmamış paket siparişler',
            onTap: () => onNavigate('tables'),
          ),
          _Live(
            icon: Icons.delivery_dining_outlined,
            label: 'Online Aktif',
            value: '${live.onlineNew + live.onlinePreparing + live.onlineReady}',
            detail: 'Yeni ${live.onlineNew} · Hazırlanıyor '
                '${live.onlinePreparing} · Hazır ${live.onlineReady}',
            alert: live.onlineNew > 0,
            onTap: () => onNavigate('online'),
          ),
          _Live(
            icon: Icons.money_outlined,
            label: 'Bugün Nakit Tahsilat',
            value: formatTry(collected.cashCents),
            detail: 'Kart ${formatTry(collected.cardCents)} · iade düşülmüş',
            onTap: () => onNavigate('reports'),
          ),
          _Live(
            icon: Icons.pending_actions_outlined,
            label: 'Ödenmemiş',
            value: formatTry(live.unpaidCents),
            detail: live.cancelledToday == 0
                ? 'Açık masa ve Gel-Al bakiyesi'
                : 'Bugün ${live.cancelledToday} iptal',
            onTap: () => onNavigate('payments'),
          ),
          _Live(
            icon: Icons.menu_book_outlined,
            label: 'Açık Hesaplar',
            value: formatTry(accounts.fold<int>(0, (sum, a) => sum + a.dueCents)),
            detail: '${accounts.length} müşteri · Gel-Al veresiye',
            onTap: () => onNavigate('open-accounts'),
          ),
        ]),
        const SizedBox(height: 18),
        if (platformPanel != null) ...[
          platformPanel!,
          const SizedBox(height: 16),
        ],
        const _SectionLabel('Satış Analizi'),
        const SizedBox(height: 8),
        DashboardSales(state: state, businessDay: businessDay, showSummary: false),
        const SizedBox(height: 16),
        _Grid(minTileWidth: 320, children: [
          _ChannelMix(sales: today),
          _TopProducts(rows: top, peak: peak),
        ]),
        const SizedBox(height: 16),
        const _SectionLabel('Ciro ve Tahsilat Detayı'),
        const SizedBox(height: 8),
        if (onEdit != null) ...[
          Align(alignment: Alignment.centerRight, child: FilledButton.tonalIcon(
            key: const ValueKey('manual-daily-sales'),
            icon: const Icon(Icons.edit_calendar_outlined),
            label: const Text('Günlük Platform Cirosu Gir'),
            onPressed: () => showDialog<void>(context: context,
              builder: (_) => _ManualDailySalesDialog(state: state,
                day: businessDay, onEdit: onEdit!)),
          )),
          const SizedBox(height: 8),
        ],
        _SalesBreakdown(sales: today),
        if (today.hasManualDaily) const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Manuel günlük toplamlar API tutarının yerine geçer. '
            'Bu özet ve satış grafiğinde geçerlidir; Finans ve bulut henüz dahil değildir.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted))),

        const SizedBox(height: 12),
        _Reconciliation(r: dayReconciliation(state, businessDay)),
        const SizedBox(height: 8),
        const Text('Gel-Al ciroya yalnız tahsilat tarihinde girer; iadeler netten düşülür. '
          'Sipariş adedi ve sepet ortalaması sipariş tarihine göredir. '
          'İçe aktarılan net tutarlar platform bildiriminden; diğer tutarlar Finans oranlarından hesaplanır. '
          'Aylık manuel gelir, işletme giderleri ve gerçek banka ödemeleri dahil değildir.',
          style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
        const SizedBox(height: 18),
      ],
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.children, required this.minTileWidth, this.equalHeight = false});
  final List<Widget> children;
  final double minTileWidth;
  final bool equalHeight;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = children.length;
      final fit = ((box.maxWidth + 12) / (minTileWidth + 12)).floor().clamp(1, n);
      // Balance rows (5 tiles on 4 columns → 3 + 2, not 4 + 1).
      final rows = (n / fit).ceil();
      final columns = (n / rows).ceil();
      final width = (box.maxWidth - 12 * (columns - 1)) / columns;
      if (equalHeight) {
        return Column(children: [
          for (var start = 0; start < n; start += columns) ...[
            if (start > 0) const SizedBox(height: 12),
            IntrinsicHeight(child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var col = 0; col < columns; col++) ...[
                  if (col > 0) const SizedBox(width: 12),
                  Expanded(child: start + col < n
                    ? children[start + col] : const SizedBox()),
                ],
              ],
            )),
          ],
        ]);
      }
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [for (final c in children) SizedBox(width: width, child: c)],
      );
    },
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
    style: const TextStyle(fontSize: 11.5, letterSpacing: 1.1,
      fontWeight: FontWeight.w800, color: NohutBrand.muted));
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xffFFF6E0),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xffEED9A6)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, size: 18, color: Color(0xff8A6516)),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(TextSpan(children: [
            const TextSpan(text: 'Online satış verileri eksik olabilir · ',
              style: TextStyle(fontWeight: FontWeight.w700)),
            TextSpan(text: text),
          ]), style: const TextStyle(color: Color(0xff6B4E10), fontSize: 13)),
        ),
      ],
    ),
  );
}

class _Delta extends StatelessWidget {
  const _Delta(this.label, this.change, {super.key, this.onDark = false});
  final String label;
  final double? change;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final muted = onDark ? const Color(0xffBFD6C8) : NohutBrand.muted;
    final value = change;
    if (value == null) {
      return Text('$label —', style: TextStyle(fontSize: 12, color: muted));
    }
    final flat = value.abs() < 0.5;
    final color = flat
        ? muted
        : value > 0
            ? (onDark ? const Color(0xff9FE0B5) : _up)
            : (onDark ? const Color(0xffFFB4A8) : _down);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: TextStyle(fontSize: 12, color: muted)),
        Icon(flat ? Icons.remove : value > 0
            ? Icons.arrow_upward : Icons.arrow_downward,
          size: 13, color: color),
        Text('%${value.abs().toStringAsFixed(0)}', style: TextStyle(
          fontSize: 12, fontWeight: FontWeight.w800, color: color)),
      ],
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({
    required this.icon,
    required this.label,
    required this.value,
    this.yesterday,
    this.lastWeek,
    this.detail,
    this.highlight = false,
  });
  final IconData icon;
  final String label, value;
  final String? detail;
  final double? yesterday, lastWeek;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final fg = highlight ? Colors.white : NohutBrand.ink;
    final muted = highlight ? const Color(0xffBFD6C8) : NohutBrand.muted;
    return Container(
      constraints: const BoxConstraints(minHeight: 128),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: highlight ? NohutBrand.green : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: highlight ? NohutBrand.green : _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: MediaQuery.textScalerOf(context).scale(13) * 2.8,
            ),
            child: Row(children: [
              Icon(icon, size: 18, color: highlight ? NohutBrand.gold : NohutBrand.green),
              const SizedBox(width: 8),
              Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, height: 1.4,
                  fontWeight: FontWeight.w700, color: muted))),
            ]),
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, key: ValueKey('overview-kpi-$label'), style: TextStyle(
              fontSize: 28, fontWeight: FontWeight.w900, color: fg)),
          ),
          const SizedBox(height: 6),
          if (detail != null)
            Text(detail!,
              style: TextStyle(fontSize: 12, color: muted))
          else ...[
            Wrap(spacing: 12, children: [
              _Delta('Dün', yesterday, onDark: highlight,
                key: ValueKey('overview-daily-$label-yesterday')),
              _Delta('Geçen hafta', lastWeek, onDark: highlight,
                key: ValueKey('overview-daily-$label-week')),
            ]),
          ],
        ],
      ),
    );
  }
}

class _LocalComparison extends StatelessWidget {
  const _LocalComparison({required this.label, required this.keyLabel,
    required this.value, required this.yesterday, required this.lastWeek});
  final String label, keyLabel, value;
  final double? yesterday, lastWeek;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: const Color(0xffF3F6F3),
      borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
      const SizedBox(height: 4),
      Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Wrap(spacing: 12, runSpacing: 2, children: [
        _Delta('Dün', yesterday, key: ValueKey('overview-local-$keyLabel-yesterday')),
        _Delta('Geçen hafta', lastWeek, key: ValueKey('overview-local-$keyLabel-week')),
      ]),
    ]),
  );
}

/// A platform's own recorded gross remains comparable even when the fee
/// rate (or order count) is unknown. Missing records are not zero sales.
class _PlatformSalesCard extends StatelessWidget {
  const _PlatformSalesCard({required this.current, required this.yesterday,
    required this.lastWeek});
  final DeliveryNetEstimate current, yesterday, lastWeek;

  bool recorded(DeliveryNetEstimate p) => p.manual || p.orderCount > 0;
  double? grossChange(DeliveryNetEstimate previous) =>
      recorded(current) && recorded(previous)
        ? percentChange(current.grossCents, previous.grossCents) : null;

  @override
  Widget build(BuildContext context) {
    final known = recorded(current);
    final source = current.source;
    final rate = current.effectiveDeductionPercent;
    final net = current.estimatedNetCents;
    return _Panel(
      title: source,
      trailing: Container(width: 34, height: 34, decoration: BoxDecoration(
        color: (_channelColors[source] ?? NohutBrand.green).withValues(alpha: .10),
        borderRadius: BorderRadius.circular(10)),
        child: Icon(Icons.delivery_dining_outlined, size: 20, color: _channelColors[source])),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(known ? formatTry(current.grossCents) : '—',
          key: ValueKey('overview-platform-$source-gross'),
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
        const Text('Brüt Ciro', style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
        const SizedBox(height: 6),
        Text('${current.reportedNetCents != null ? 'Bildirilen Net' : 'Tahmini Net'}: ${known && net != null ? formatTry(net) : '—'}',
          key: ValueKey('overview-platform-$source-net'),
          style: const TextStyle(fontWeight: FontWeight.w700, color: NohutBrand.green)),
        Wrap(spacing: 12, runSpacing: 4, children: [
          Text('Kesinti: ${rate == null ? '—' : '%${rate.toStringAsFixed(2).replaceAll('.', ',')}'}'),
          Text('Sipariş: ${known && current.orderCountKnown ? current.orderCount : '—'}'),
        ]),
        Text(current.reportedNetCents != null ? 'İçe aktarılan platform bildirimi' : current.manual ? 'Manuel günlük kayıt' :
          known ? 'Kayıtlı teslim edilmiş siparişler' : 'Kayıt yok / veri doğrulanmadı',
          style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
        const SizedBox(height: 8),
        const Divider(height: 18, color: _border),
        const Text('Brüt değişim', style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
        Wrap(spacing: 12, children: [
          _Delta('Dün', grossChange(yesterday),
            key: ValueKey('overview-platform-$source-yesterday')),
          _Delta('Geçen hafta', grossChange(lastWeek),
            key: ValueKey('overview-platform-$source-week')),
        ]),
      ]),
    );
  }
}

/// Daily sales, not settlement or profit. Keep each platform's configured
/// effective deduction visible; missing rates and disconnected data are not zero.
class _SalesBreakdown extends StatelessWidget {
  const _SalesBreakdown({required this.sales});
  final DaySales sales;

  String money(int? amount) => amount == null ? '—' : formatTry(amount);
  String rate(double? value) => value == null ? 'Belirtilmedi'
      : '%${value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '').replaceAll('.', ',')}';

  @override
  Widget build(BuildContext context) {
    final columns = ['Kanal', 'Sipariş', 'Brüt / Tahsilat', 'Kesinti %', 'Kesinti / İade ₺', 'Net (tahmini)'];
    Widget cell(String value, {bool first = false, bool heading = false,
        bool total = false, Color? color, String? key}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 7),
      child: Text(value, key: key == null ? null : ValueKey(key),
        textAlign: first ? TextAlign.left : TextAlign.right,
        style: TextStyle(fontSize: 12.5,
          fontWeight: heading || total ? FontWeight.w800 : FontWeight.w600,
          color: color ?? (heading ? NohutBrand.muted : NohutBrand.ink))),
    );
    TableRow row(List<String> values, {bool heading = false, bool total = false,
        String? source, Color? color}) => TableRow(
      decoration: BoxDecoration(color: heading ? const Color(0xffF0F4F1)
        : total ? const Color(0xffEAF3ED) : Colors.white),
      children: [
        for (var i = 0; i < values.length; i++)
          cell(values[i], first: i == 0, heading: heading, total: total,
            color: !heading && i == 5 ? NohutBrand.green
              : !heading && i == 0 ? color : null,
            key: total && i == 2 ? 'overview-total-gross'
              : source != null && i == 3 ? 'overview-rate-$source' : null),
      ],
    );
    final entries = sales.deliveryEstimates;
    return _Panel(
      title: 'Satış ve platform kesintileri',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBuilder(builder: (context, box) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: box.maxWidth < 660 ? 660 : box.maxWidth,
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const {
                0: FlexColumnWidth(1.6), 1: FlexColumnWidth(.65),
                2: FlexColumnWidth(1.1), 3: FlexColumnWidth(.95),
                4: FlexColumnWidth(1.1), 5: FlexColumnWidth(1.2),
              },
              border: const TableBorder(horizontalInside: BorderSide(color: _border)),
              children: [
                row(columns, heading: true),
                row(['Masa', '${sales.channelOrders['Masa']}', money(sales.channelCents['Masa']),
                  '—', '—', money(sales.channelCents['Masa'])]),
                row(['Gel-Al · Tahsilat', '${sales.channelOrders['Gel-Al']}', money(sales.channelCents['Gel-Al']),
                  '—', money(sales.gelAlRefundCents),
                  money((sales.channelCents['Gel-Al'] ?? 0) - sales.gelAlRefundCents)]),
                for (final p in entries)
                  row([p.manual ? '${p.source} · Manuel' : p.source,
                    p.orderCountKnown && (p.manual || p.orderCount > 0) ? '${p.orderCount}' : '—',
                    !p.manual && p.orderCount == 0 ? '—' : money(p.grossCents), rate(p.effectiveDeductionPercent),
                    !p.manual && p.orderCount == 0 ? '—' : money(p.deductionCents),
                    !p.manual && p.orderCount == 0 ? '—' : money(p.estimatedNetCents)],
                    source: p.source, color: _channelColors[p.source]),
                row(['Toplam', sales.orderCountComplete ? '${sales.orders}' : '—', money(sales.revenueCents), '—',
                  money(sales.onlineDeductionCents == null ? null : sales.onlineDeductionCents! + sales.gelAlRefundCents), money(sales.estimatedNetRevenueCents)], total: true),
              ],
            ),
          ),
        )),
        const SizedBox(height: 10),
        Wrap(spacing: 20, runSpacing: 6, children: [
          Text('Yerel ortalama: ${money(sales.localAverageCents)}',
            style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
          Text('Sipariş brüt ortalaması: ${money(sales.orderCountComplete ? sales.averageCents : null)}',
            style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
          Text('Online net: ${money(sales.estimatedOnlineNetCents)}',
            style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
        ]),
        if (sales.unknownDeductionSources.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Kesinti oranı eksik: ${sales.unknownDeductionSources.join(', ')}',
            style: const TextStyle(color: _down, fontSize: 12)),
        ],
        const SizedBox(height: 6),
        const Text('— : kayıt yok veya tutar doğrulanmadı. İçe aktarılan net tutar bildirimden, diğer oranlar Finans ayarlarından alınır.',
          style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
      ]),
    );
  }
}

class _Live extends StatelessWidget {
  const _Live({
    required this.icon,
    required this.label,
    required this.value,
    required this.detail,
    required this.onTap,
    this.alert = false,
  });
  final IconData icon;
  final String label, value, detail;
  final VoidCallback onTap;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    const alertColor = Color(0xff325577);
    return Material(
      color: alert ? const Color(0xffEAF1F8) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: alert ? alertColor.withValues(alpha: 0.5) : _border),
          ),
          child: Row(
            children: [
              Container(
                width: 40, height: 40,
                decoration: BoxDecoration(
                  color: (alert ? alertColor : NohutBrand.green)
                      .withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 21,
                  color: alert ? alertColor : NohutBrand.green),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: const TextStyle(fontSize: 12,
                      color: NohutBrand.muted, fontWeight: FontWeight.w600)),
                    Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800,
                        color: alert ? alertColor : NohutBrand.ink)),
                    Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5,
                        color: NohutBrand.muted)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 18, color: Color(0xffA9B3AD)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(child: Text(title, style: const TextStyle(
            fontSize: 16, fontWeight: FontWeight.w800))),
          ?trailing,
        ]),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

class _ChannelMix extends StatelessWidget {
  const _ChannelMix({required this.sales});
  final DaySales sales;

  @override
  Widget build(BuildContext context) {
    final total = sales.revenueCents;
    final channels = [
      for (final c in overviewChannels)
        if ((sales.channelOrders[c] ?? 0) > 0 || (sales.channelCents[c] ?? 0) > 0) c,
    ];
    return _Panel(
      title: 'Kanal Dağılımı · Gel-Al Tahsilat',
      trailing: Text(formatTry(total), style: const TextStyle(
        fontWeight: FontWeight.w800, color: NohutBrand.green)),
      child: total <= 0
          ? const Text('Bugün henüz satış yok.',
              style: TextStyle(color: NohutBrand.muted))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 12,
                    child: Row(children: [
                      for (final c in channels)
                        Expanded(
                          flex: ((sales.channelCents[c]! * 1000) / total)
                              .round().clamp(1, 1000),
                          child: Container(color: _channelColors[c]),
                        ),
                    ]),
                  ),
                ),
                const SizedBox(height: 10),
                for (final c in channels)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Container(width: 10, height: 10,
                        decoration: BoxDecoration(
                          color: _channelColors[c],
                          borderRadius: BorderRadius.circular(3))),
                      const SizedBox(width: 8),
                      Expanded(child: Text(c, style: const TextStyle(
                        fontWeight: FontWeight.w600))),
                      Text(sales.deliveryEstimates.any((p) => p.source == c && !p.orderCountKnown)
                        ? 'Adet —' : '${sales.channelOrders[c]} sipariş',
                        style: const TextStyle(fontSize: 12,
                          color: NohutBrand.muted)),
                      SizedBox(
                        width: 48,
                        child: Text(
                          '%${(sales.channelCents[c]! * 100 / total).toStringAsFixed(0)}',
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 12,
                            color: NohutBrand.muted)),
                      ),
                      SizedBox(
                        width: 96,
                        child: Text(formatTry(sales.channelCents[c]!),
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ]),
                  ),
              ],
            ),
    );
  }
}

class _TopProducts extends StatelessWidget {
  const _TopProducts({required this.rows, required this.peak});
  final List<ProductSales> rows;
  final ({int hour, int orders})? peak;

  @override
  Widget build(BuildContext context) {
    final best = rows.isEmpty ? 1 : rows.first.quantity;
    final busiest = peak;
    return _Panel(
      title: 'En Çok Satanlar',
      trailing: busiest == null ? null : Tooltip(
        message: 'Bugün en çok siparişin geldiği saat',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: const Color(0xffF1F4F2),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'Yoğun saat ${busiest.hour.toString().padLeft(2, '0')}:00 · '
            '${busiest.orders} sipariş',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
              color: NohutBrand.green)),
        ),
      ),
      child: rows.isEmpty
          ? const Text('Bugün henüz ürün satılmadı.',
              style: TextStyle(color: NohutBrand.muted))
          : Column(
              children: [
                for (final (i, p) in rows.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      SizedBox(width: 22, child: Text('${i + 1}',
                        style: const TextStyle(fontWeight: FontWeight.w800,
                          color: NohutBrand.gold))),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(child: Text(p.name,
                                maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600))),
                              Text('${p.quantity} adet',
                                style: const TextStyle(fontSize: 12,
                                  color: NohutBrand.muted)),
                              const SizedBox(width: 10),
                              SizedBox(width: 86, child: Text(
                                formatTry(p.cents),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700))),
                            ]),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: p.quantity / best,
                                minHeight: 5,
                                color: NohutBrand.green,
                                backgroundColor: const Color(0xffEEF2EF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ]),
                  ),
                const SizedBox(height: 4),
                const Text('Masa ve Gel-Al satışları',
                  style: TextStyle(fontSize: 11.5, color: NohutBrand.muted)),
              ],
            ),
    );
  }
}


/// Explains the difference between sales and Nakit + Kart, line by line.
class _Reconciliation extends StatelessWidget {
  const _Reconciliation({required this.r});
  final DayReconciliation r;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, int cents, {bool strong = false, String sign = ''}) =>
        Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(
            fontWeight: strong ? FontWeight.w800 : FontWeight.w500))),
          Text('$sign${formatTry(cents)}', style: TextStyle(
            fontWeight: strong ? FontWeight.w800 : FontWeight.w600)),
        ]));
    return Card(
      key: const ValueKey('overview-reconciliation'),
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(Icons.balance_outlined),
        title: const Text('Mutabakat · Satış ve Nakit + Kart farkı'),
        subtitle: Text(r.residualCents == 0
            ? 'Rakamlar birbiriyle uyumlu'
            : 'Açıklanamayan fark ${formatTry(r.residualCents)}'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        children: [
          row('Satış (Performans: bugün açılan hesaplar)', r.salesCents),
          row('Henüz ödenmemiş bakiye', r.unpaidCents, sign: '− '),
          if (r.paidLaterCents != 0)
            row('Sonraki günlerde tahsil edilen', r.paidLaterCents, sign: '− '),
          if (r.otherReceiptsCents != 0)
            row('Önceki günlerden / iptal hesaplardan tahsilat', r.otherReceiptsCents, sign: '+ '),
          if (r.residualCents != 0)
            row('Açıklanamayan fark', r.residualCents.abs(), sign: r.residualCents > 0 ? '+ ' : '− '),
          const Divider(),
          row('Nakit + Kart (iade düşülmüş)', r.collectedCents, strong: true, sign: '= '),
          if (r.refundCents > 0)
            Align(alignment: Alignment.centerLeft, child: Text(
              'İade bugün: ${formatTry(r.refundCents)} (Nakit + Kart içinde düşülmüştür)',
              style: const TextStyle(color: NohutBrand.muted, fontSize: 12.5))),
        ],
      ),
    );
  }
}


/// Local daily totals are declarations, not individual orders or bank receipts.
class _ManualDailySalesDialog extends StatefulWidget {
  const _ManualDailySalesDialog({required this.state, required this.day,
    required this.onEdit});
  final Json state;
  final String day;
  final bool Function(void Function(Json state)) onEdit;
  @override
  State<_ManualDailySalesDialog> createState() => _ManualDailySalesDialogState();
}

class _ManualDailySalesDialogState extends State<_ManualDailySalesDialog> {
  late String day = widget.day;
  String source = manualDailySources.first;
  final gross = TextEditingController();
  final count = TextEditingController();
  String? error;
  Json? get record => manualDailyPlatformSale(widget.state, source, day);
  bool get active => record != null && record!['voided'] != true;

  @override
  void initState() {
    super.initState();
    load();
  }

  void load() {
    final r = active ? record : null;
    final cents = r?['grossCents'] as int?;
    gross.text = cents == null ? '' : '${cents ~/ 100},${(cents % 100).toString().padLeft(2, '0')}';
    count.text = r?['orderCount']?.toString() ?? '';
    error = null;
  }

  int? get amount {
    final raw = gross.text.trim();
    if (!RegExp(r'^\d{1,9}(?:[,.]\d{1,2})?$').hasMatch(raw)) return null;
    final parts = raw.split(RegExp(r'[,.]'));
    return int.parse(parts.first) * 100 +
        (parts.length == 2 ? int.parse(parts[1].padRight(2, '0')) : 0);
  }

  void save({bool withdraw = false}) {
    final value = withdraw ? (record?['grossCents'] as int?) : amount;
    final rawCount = count.text.trim();
    final orders = withdraw ? (record?['orderCount'] as int?)
        : (rawCount.isEmpty ? null : int.tryParse(rawCount));
    if (value == null || (!withdraw && rawCount.isNotEmpty &&
        (!RegExp(r'^\d+$').hasMatch(rawCount) || orders == null))) {
      setState(() => error = 'Geçerli bir brüt tutar ve sipariş adedi girin.');
      return;
    }
    final ok = widget.onEdit((db) => saveManualDailyPlatformSale(db,
      source: source, day: day, grossCents: value, orderCount: orders,
      expectedUpdatedAt: record?['updatedAt'] as String?, withdraw: withdraw));
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    gross.dispose();
    count.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rate = deliveryDeductionPercent(widget.state, source);
    final value = amount;
    final fee = value == null || rate == null ? null : (value * rate / 100).round();
    return AlertDialog(
      title: const Text('Günlük Platform Cirosu'),
      content: SizedBox(width: 430, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            initialValue: source, decoration: const InputDecoration(labelText: 'Platform'),
            items: [for (final p in manualDailySources)
              DropdownMenuItem(value: p, child: Text(p))],
            onChanged: (p) { if (p != null) setState(() { source = p; load(); }); }),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(turkishLongDate(day)),
            onPressed: () async {
              final picked = await showDatePicker(context: context,
                initialDate: DateTime.parse(day), firstDate: DateTime(2020),
                lastDate: DateTime.parse(widget.day));
              if (picked != null && mounted) setState(() {
                day = picked.toIso8601String().substring(0, 10); load();
              });
            }),
          const SizedBox(height: 10),
          TextField(controller: gross, key: const ValueKey('manual-daily-gross'),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Brüt Ciro (₺)', hintText: '1500,00'),
            onChanged: (_) => setState(() {})),
          const SizedBox(height: 10),
          TextField(controller: count, key: const ValueKey('manual-daily-count'),
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Sipariş adedi (isteğe bağlı)')),
          const SizedBox(height: 12),
          if (record?['reportedNetCents'] != null) const Text('Bu kayıt CSV bildirimi içerir. Manuel kaydetmek bildirilen neti tahmine çevirir; eski veri geçmişte kalır.', style: TextStyle(color: _down, fontSize: 12)),
          Text('Kesinti oranı: ${rate == null ? 'Belirtilmedi' : '%${rate.toString().replaceAll('.', ',')}'}'),
          Text('Kesinti: ${fee == null ? '—' : formatTry(fee)}'),
          Text('Tahmini net: ${fee == null || value == null ? '—' : formatTry(value - fee)}',
            style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          const Text('Manuel tutar seçilen günün API toplamının yerine geçer. '
            'Gerçek tahsilat değildir. Şimdilik yalnızca Windows Genel Bakış için geçerlidir.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
          if (error != null) Text(error!, style: const TextStyle(color: _down)),
        ],
      ))),
      actions: [
        if (active) TextButton(onPressed: () async {
          final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
            title: const Text('Günlük Kaydı Sil'),
            content: Text('$source · $day kaydı kaldırılacak. Eski değerler geçmişte saklanacak; varsa API verisine dönülecek.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sil')),
            ],
          ));
          if (confirmed == true && mounted) save(withdraw: true);
        }, child: const Text('Günlük Kaydı Sil')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Vazgeç')),
        FilledButton(onPressed: save, child: const Text('Kaydet')),
      ],
    );
  }
}


/// Imported order evidence; edit access only excludes local statement rows.
class _ImportedYemeksepetiOrders extends StatelessWidget {
  const _ImportedYemeksepetiOrders({required this.rows, required this.day,
    this.updatedAt, this.onEdit});
  final List<Json> rows;
  final String day;
  final String? updatedAt;
  final bool Function(void Function(Json state))? onEdit;

  Future<void> exclude(BuildContext context, Json row) async {
    final edit = onEdit;
    final stamp = updatedAt;
    if (edit == null || stamp == null) return;
    final id = row['id'] as String;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('İçe Aktarılan Siparişi Sil'),
      content: Text('$id yalnızca yerel Yemeksepeti kaydından kaldırılacak. '
        'Günlük toplam yeniden hesaplanır; geçmiş korunur. Platformdaki sipariş iptal edilmez.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sil')),
      ],
    ));
    if (confirmed == true && context.mounted) {
      edit((db) => excludeImportedYemeksepetiOrder(db, day: day,
        id: id, expectedUpdatedAt: stamp));
    }
  }
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(side: const BorderSide(color: _border),
      borderRadius: BorderRadius.circular(12)),
    clipBehavior: Clip.antiAlias,
    child: ExpansionTile(
      key: const ValueKey('imported-yemeksepeti-orders'),
      title: const Text('Yemeksepeti · İçe Aktarılan Siparişler'),
      subtitle: Text('${rows.length} kayıt · ${onEdit == null ? 'yalnız görüntüleme' : 'yerel kayıtlar'}'),
      children: [
        SizedBox(height: (rows.length * 64.0).clamp(64.0, 320.0).toDouble(),
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (_, i) {
              final r = rows[i];
              final cancelled = r['status'] == 'cancelled';
              return ListTile(dense: true,
                onTap: () => showImportedYemeksepetiDetails(context, day, r),
                leading: Icon(cancelled ? Icons.cancel_outlined : Icons.check_circle_outline,
                  color: cancelled ? _down : _up),
                title: Text('${r['time']}  ·  ${r['id']}'),
                subtitle: Text(cancelled ? 'İptal Edildi' : 'Teslim Edildi'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Column(mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text('Brüt ${formatTry(r['grossCents'] as int)}'),
                      Text(cancelled ? 'Net —' : 'Net ${formatTry(r['netCents'] as int)}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    ]),
                  if (onEdit != null && updatedAt != null)
                    IconButton(
                      key: ValueKey('exclude-yemeksepeti-${r['id']}'),
                      tooltip: 'İçe aktarılan kaydı sil',
                      icon: const Icon(Icons.delete_outline, color: _down),
                      onPressed: () => exclude(context, r)),
                ]),
              );
            })),
      ],
    ),
  );
}

class _YemeksepetiImportDialog extends StatefulWidget {
  const _YemeksepetiImportDialog({required this.state, required this.onEdit});
  final Json state;
  final bool Function(void Function(Json state)) onEdit;
  @override
  State<_YemeksepetiImportDialog> createState() => _YemeksepetiImportDialogState();
}

class _YemeksepetiImportDialogState extends State<_YemeksepetiImportDialog> {
  YemeksepetiStatement? preview;
  String? snapshot, error;
  bool replace = false, loading = false, complete = false;

  Future<void> choose() async {
    setState(() { loading = true; error = null; preview = null; replace = false; complete = false; });
    try {
      final file = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'CSV', extensions: ['csv']),
      ]);
      if (file == null) return;
      if (await file.length() > 2000000) {
        throw const FormatException('CSV dosyası çok büyük.');
      }
      final parsed = YemeksepetiStatement.parse(await file.readAsString());
      if (!mounted) return;
      setState(() { preview = parsed; snapshot = parsed.snapshot(widget.state); });
    } catch (e) {
      if (mounted) setState(() { error = e is FormatException ? e.message : 'Dosya okunamadı.'; });
    } finally {
      if (mounted) setState(() { loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = preview;
    final conflicts = p?.existingDays(widget.state) ?? 0;
    return AlertDialog(
      title: const Text('Yemeksepeti · CSV Aktar'),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Yemeksepeti orderDetails CSV dosyasını doğrudan seçin. Ara Toplam ve Tahmini Kazanç kullanılır; iptaller satışa eklenmez. Önceki özel CSV biçimi de desteklenir.'),
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: loading ? null : choose,
            icon: const Icon(Icons.folder_open_outlined), label: const Text('CSV Dosyası Seç')),
          if (p != null) ...[
            const SizedBox(height: 12),
            Text('${(p.days.keys.toList()..sort()).first} – ${(p.days.keys.toList()..sort()).last}'),
            Text('${p.days.length} gün · ${p.delivered.length} teslim · ${p.rows.length - p.delivered.length} iptal'),
            Text('Brüt: ${formatTry(p.grossCents)}'),
            Text('Bildirilen net (Tahmini Kazanç): ${formatTry(p.netCents)}',
              style: const TextStyle(fontWeight: FontWeight.w800)),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: complete,
              title: const Text('Dosya, içindeki günlerin tüm Yemeksepeti siparişlerini içeriyor. API toplamlarının yerine geçeceğini onaylıyorum.'),
              onChanged: (v) => setState(() => complete = v ?? false)),
            if (conflicts > 0) CheckboxListTile(contentPadding: EdgeInsets.zero, value: replace,
              title: Text('$conflicts mevcut günlük kaydı kaldır ve CSV ile değiştir (eski değerler geçmişte korunur).'),
              onChanged: (v) => setState(() => replace = v ?? false)),
          ],
          if (error != null) Text(error!, style: const TextStyle(color: _down)),
          const SizedBox(height: 8),
          const Text('Yalnız Windows Genel Bakış ve günlük satış grafiği; kasa, Finans ve bulut değişmez.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(onPressed: p == null || !complete || (conflicts > 0 && !replace) || loading
          ? null : () {
            final ok = widget.onEdit((db) => p.apply(db,
              expectedSnapshot: snapshot!, replaceExisting: replace));
            if (ok && mounted) Navigator.pop(context);
          }, child: const Text('İçe Aktar')),
      ],
    );
  }
}
