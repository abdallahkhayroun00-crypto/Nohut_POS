import 'package:flutter/material.dart';

import 'brand.dart';
import 'customer_accounts.dart';
import 'dashboard_sales.dart';
import 'overview_metrics.dart';
import 'platform_net.dart';
import 'pos_logic.dart';
import 'staff_stats.dart';
import 'work_import.dart' show WorkRecordsDialog;
import 'workforce.dart';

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
    this.read,
  });
  /// Current state for dialogs that stay open across edits.
  final Json Function()? read;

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
    final yesterday = daySales(state, shiftDay(businessDay, -1),
      untilMinute: minute);
    final lastWeek = daySales(state, shiftDay(businessDay, -7),
      untilMinute: minute);
    final comparableYesterday = !today.hasManualDaily &&
        !hasManualDailySales(state, shiftDay(businessDay, -1));
    final comparableWeek = !today.hasManualDaily &&
        !hasManualDailySales(state, shiftDay(businessDay, -7));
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
    final accountsCents = accounts.fold<int>(0, (sum, a) => sum + a.dueCents);
    final unpaidToday = dayUnpaid(state, businessDay);
    final month = monthToDateSales(state, businessDay);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ChannelTotals(state: state, today: today, yesterday: comparableYesterday ? yesterday : null, businessDay: businessDay),
        const SizedBox(height: 12),
        _Grid(minTileWidth: 210, equalHeight: true, children: [
          _Kpi(
            icon: Icons.payments_outlined,
            label: 'Bugünkü Net Ciro · Tahmini',
            value: moneyOrUnknown(net),
            yesterday: comparableYesterday ? netChange(net, yesterday.estimatedNetRevenueCents) : null,
            lastWeek: comparableWeek ? netChange(net, lastWeek.estimatedNetRevenueCents) : null,
            highlight: true,
          ),
          _Kpi(
            icon: Icons.receipt_long_outlined,
            label: 'Sipariş',
            value: today.orderCountComplete ? '${today.orders}' : '—',
            yesterday: comparableYesterday ? percentChange(today.orders, yesterday.orders) : null,
            lastWeek: comparableWeek ? percentChange(today.orders, lastWeek.orders) : null,
          ),
          _Kpi(
            icon: Icons.shopping_basket_outlined,
            label: 'Net Ortalama Sepet · Tahmini',
            value: moneyOrUnknown(netAverage),
            yesterday: comparableYesterday ? netChange(netAverage, yesterday.estimatedNetAverageCents) : null,
            lastWeek: comparableWeek ? netChange(netAverage, lastWeek.estimatedNetAverageCents) : null,
          ),
        ]),
        const SizedBox(height: 12),
        // Owner 2026-12-21: three money cards next to Bugün Toplam.
        _Grid(minTileWidth: 250, children: [
          _Live(
            key: const ValueKey('overview-open-accounts'),
            icon: Icons.account_balance_wallet_outlined,
            label: 'Açık Hesaplar',
            value: formatTry(accountsCents),
            detail: accounts.isEmpty ? 'Açık hesap yok'
                : '${accounts.length} müşteri · Gel-Al veresiye',
            onTap: () => onNavigate('open-accounts'),
          ),
          _Live(
            key: const ValueKey('overview-unpaid'),
            icon: Icons.pending_actions_outlined,
            label: 'Bugün Ödenmemiş',
            value: formatTry(unpaidToday.cents),
            detail: unpaidToday.orders == 0 ? 'Bugünkü siparişlerin hepsi ödendi'
                : '${unpaidToday.orders} sipariş · ödenince ciroya girer'
                  '${live.cancelledToday > 0 ? ' · ${live.cancelledToday} iptal' : ''}',
            onTap: () => onNavigate('payments'),
          ),
          _Live(
            key: const ValueKey('overview-month'),
            icon: Icons.calendar_month_outlined,
            label: 'Bu Ay',
            value: formatTry(month.revenueCents),
            detail: '${month.orders} sipariş · ayın 1\'inden bugüne'
                '${month.netCents == null ? '' : ' · net ${formatTry(month.netCents!)}'}',
            onTap: () => onNavigate('reports'),
          ),
        ]),
        const SizedBox(height: 12),
        if (onlineWarning != null) ...[
          _Notice(text: onlineWarning!),
          const SizedBox(height: 12),
        ],
        // Owner 2026-12-21: the week's Vardiya next to the actual Mesai.
        const _SectionLabel('Bu Haftanın Vardiyası'),
        const SizedBox(height: 8),
        WeekRoster(state: state, businessDay: businessDay,
          onOpen: onEdit == null ? null : (employee) => showDialog<void>(
            context: context, builder: (_) => WorkRecordsDialog(
              read: read ?? () => state, employee: employee, edit: onEdit!))),
        const SizedBox(height: 12),
        const _SectionLabel('Personel Özeti · Saat ve Ücret'),
        const SizedBox(height: 8),
        StaffStatsPanel(state: state, businessDay: businessDay),
        const SizedBox(height: 12),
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
            'Bu özet, satış grafiği, Raporlar, Finans ve bulutta geçerlidir.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted))),

        const SizedBox(height: 12),
        _Reconciliation(r: dayReconciliation(state, businessDay)),
        const SizedBox(height: 8),
        const Text('Masa ve Gel-Al ciroya yalnız ödendiğinde (tahsilat tarihinde), online siparişler teslim edildiğinde girer; iadeler netten düşülür. '
          'Sipariş adedi ve sepet ortalaması sipariş tarihine göredir. '
          'Kesinti sonrası tutarlar Finans ayarlarındaki oranlarla tahmin edilir. '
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
  const _Delta(this.label, this.change, {this.onDark = false});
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
    this.highlight = false,
  });
  final IconData icon;
  final String label, value;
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
              minHeight: MediaQuery.textScalerOf(context).scale(13) * 3.2,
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
          Wrap(
              spacing: 12,
              children: [
                Tooltip(
                  message: 'Dün aynı saate kadar',
                  child: _Delta('Dün', yesterday, onDark: highlight),
                ),
                Tooltip(
                  message: 'Geçen hafta aynı gün, aynı saate kadar',
                  child: _Delta('Geçen hafta', lastWeek, onDark: highlight),
                ),
              ],
            ),
        ],
      ),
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
                row(['Masa · Tahsilat', '${sales.channelOrders['Masa']}', money(sales.channelCents['Masa']),
                  '—', money(sales.masaRefundCents),
                  money((sales.channelCents['Masa'] ?? 0) - sales.masaRefundCents)]),
                row(['Gel-Al · Tahsilat', '${sales.channelOrders['Gel-Al']}', money(sales.channelCents['Gel-Al']),
                  '—', money(sales.gelAlRefundCents),
                  money((sales.channelCents['Gel-Al'] ?? 0) - sales.gelAlRefundCents)]),
                for (final p in entries)
                  row([p.manual ? '${p.source} · Manuel' : p.source,
                    p.orderCountKnown && (p.manual || p.orderCount > 0) ? '${p.orderCount}' : '—',
                    !p.manual && p.orderCount == 0 ? '—' : money(p.grossCents), rate(p.deductionPercent),
                    !p.manual && p.orderCount == 0 ? '—' : money(p.deductionCents),
                    !p.manual && p.orderCount == 0 ? '—' : money(p.estimatedNetCents)],
                    source: p.source, color: _channelColors[p.source]),
                row(['Toplam', sales.orderCountComplete ? '${sales.orders}' : '—', money(sales.revenueCents), '—',
                  money(sales.onlineDeductionCents == null ? null : sales.onlineDeductionCents! + sales.localRefundCents), money(sales.estimatedNetRevenueCents)], total: true),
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
        const Text('— : kayıt yok veya tutar doğrulanmadı. Oranlar Finans ayarlarından alınır.',
          style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
      ]),
    );
  }
}

class _Live extends StatelessWidget {
  const _Live({
    super.key,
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
    final rate = deliveryDeductionPercent(widget.state, source, day: day);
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
        if (active) TextButton(onPressed: () => save(withdraw: true),
          child: const Text('API Verisine Dön')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Vazgeç')),
        FilledButton(onPressed: save, child: const Text('Kaydet')),
      ],
    );
  }
}

/// Owner 2026-12-18: today's sales split in four — Toplam, Masa (tables,
/// reservations included), Gel-Al and Online. Gross amounts as recorded;
/// the net estimates stay in the KPI row below.
class _ChannelTotals extends StatelessWidget {
  const _ChannelTotals({required this.state, required this.today, required this.businessDay, this.yesterday});
  final Json state;
  final DaySales today;
  final DaySales? yesterday;
  final String businessDay;

  static const _online = ['Trendyol Go', 'Yemeksepeti', 'Migros Yemek'];

  @override
  Widget build(BuildContext context) {
    final masa = today.channelCents['Masa'] ?? 0, gelAl = today.channelCents['Gel-Al'] ?? 0;
    final online = today.onlineGrossCents, total = today.revenueCents;
    final masaOrders = today.channelOrders['Masa'] ?? 0, gelAlOrders = today.channelOrders['Gel-Al'] ?? 0;
    final onlineOrders = _online.fold<int>(0, (n, c) => n + (today.channelOrders[c] ?? 0));
    final reserved = asMaps(state['orders'])
        .where((o) => o['source'] == 'Masa' && o['reservation'] is Map && '${o['numberDay']}' == businessDay &&
            o['cancelled'] != true)
        .length;
    final perPlatform = [
      for (final c in _online)
        if ((today.channelCents[c] ?? 0) > 0) '${c.split(' ').first} ${formatTry(today.channelCents[c]!)}'
    ];
    double? vs(int now, int? before) => before == null || before == 0 ? null : (now - before) * 100 / before;
    final y = yesterday;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 980;
      final totalTile = _TotalTile(
        total: total,
        orders: today.orderCountComplete ? today.orders : null,
        change: vs(total, y?.revenueCents),
        parts: [
          (const Color(0xffA8D5BA), masa),
          (const Color(0xff5E9C86), gelAl),
          (NohutBrand.gold, online),
        ],
      );
      final tiles = [
        _ChannelTile(
          keyName: 'Masa',
          color: _channelColors['Masa']!,
          icon: Icons.table_restaurant_outlined,
          title: 'Masa',
          caption: 'ödenen · rezervasyon dahil',
          cents: masa,
          share: total == 0 ? 0 : masa / total,
          detail: '$masaOrders adisyon${reserved > 0 ? ' · $reserved rezervasyonlu' : ''}',
          change: vs(masa, y?.channelCents['Masa']),
        ),
        _ChannelTile(
          keyName: 'Gel-Al',
          color: _channelColors['Gel-Al']!,
          icon: Icons.shopping_bag_outlined,
          title: 'Gel-Al',
          caption: 'tahsil edilen',
          cents: gelAl,
          share: total == 0 ? 0 : gelAl / total,
          detail: '$gelAlOrders sipariş',
          change: vs(gelAl, y?.channelCents['Gel-Al']),
        ),
        _ChannelTile(
          keyName: 'Online',
          color: NohutBrand.gold,
          icon: Icons.delivery_dining_outlined,
          title: 'Online Siparişler',
          caption: 'platform brüt',
          cents: online,
          share: total == 0 ? 0 : online / total,
          detail: perPlatform.isEmpty ? '${today.orderCountComplete ? onlineOrders : '—'} sipariş' : perPlatform.join(' · '),
          change: vs(online, y?.onlineGrossCents),
        ),
      ];
      if (wide) {
        return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 13, child: totalTile),
            for (final t in tiles) ...[const SizedBox(width: 12), Expanded(flex: 10, child: t)],
          ]),
        );
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        totalTile,
        const SizedBox(height: 12),
        _Grid(minTileWidth: 220, equalHeight: true, children: tiles),
      ]);
    });
  }
}

class _TotalTile extends StatelessWidget {
  const _TotalTile({required this.total, required this.orders, required this.change, required this.parts});
  final int total;
  final int? orders;
  final double? change;
  final List<(Color, int)> parts;

  @override
  Widget build(BuildContext context) {
    final sum = parts.fold<int>(0, (n, p) => n + p.$2);
    return Container(
      key: const ValueKey('overview-channel-Toplam'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(color: NohutBrand.green, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        // A large Dün change must not push the narrow 1280 tile over its
        // edge (CI 2026-12-19): the label ellipsizes, the delta scales down.
        Row(children: [
          const Expanded(child: Text('BUGÜN TOPLAM', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, letterSpacing: 1.4, fontWeight: FontWeight.w800, color: Color(0xffE2C47E)))),
          if (change != null) ...[
            const SizedBox(width: 8),
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight,
                child: _Delta('Dün', change, onDark: true))),
          ],
        ]),
        const SizedBox(height: 10),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(formatTry(total),
              key: const ValueKey('overview-total'),
              style: const TextStyle(fontSize: 38, fontWeight: FontWeight.w900, color: Colors.white)),
        ),
        Text(orders == null ? 'Sipariş adedi eksik' : '$orders sipariş · tüm kanallar',
            style: const TextStyle(fontSize: 13, color: Color(0xffBFD6C8), fontWeight: FontWeight.w600)),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 10,
            child: sum == 0
                ? const ColoredBox(color: Color(0x33FFFFFF))
                : Row(children: [
                    for (final (c, v) in parts)
                      if (v > 0) Expanded(flex: (v * 1000 ~/ sum).clamp(1, 1000), child: ColoredBox(color: c)),
                  ]),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 12, children: [
          for (final (c, label) in [(const Color(0xffA8D5BA), 'Masa'), (const Color(0xff5E9C86), 'Gel-Al'), (NohutBrand.gold, 'Online')])
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
              const SizedBox(width: 5),
              Text(label, style: const TextStyle(fontSize: 11.5, color: Color(0xffBFD6C8))),
            ]),
        ]),
      ]),
    );
  }
}

class _ChannelTile extends StatelessWidget {
  const _ChannelTile({
    required this.keyName,
    required this.color,
    required this.icon,
    required this.title,
    required this.caption,
    required this.cents,
    required this.share,
    required this.detail,
    this.change,
  });
  final String keyName, title, caption, detail;
  final Color color;
  final IconData icon;
  final int cents;
  final double share;
  final double? change;

  @override
  Widget build(BuildContext context) => Container(
        key: ValueKey('overview-channel-$keyName'),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: _border)),
        clipBehavior: Clip.antiAlias,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(width: 5, color: color),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(icon, size: 18, color: color == NohutBrand.gold ? const Color(0xff9B6F24) : color),
                  const SizedBox(width: 7),
                  Expanded(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: NohutBrand.ink))),
                  Text('%${(share * 100).round()}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: NohutBrand.muted)),
                ]),
                Text(caption, style: const TextStyle(fontSize: 11.5, color: NohutBrand.muted)),
                const SizedBox(height: 10),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(formatTry(cents), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: NohutBrand.ink)),
                ),
                const SizedBox(height: 4),
                Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: NohutBrand.muted)),
                const SizedBox(height: 6),
                if (change != null) _Delta('Dün', change),
              ]),
            ),
          ),
        ]),
      );
}


/// Mon–Sun of the business day's week: each employee's Vardiya plan and the
/// Mesai actually recorded (exact minutes; Maaş uses Mesai, never the plan).
/// Owner 2026-12-21: "Bu Haftanın Vardiyası" as a graph. One line per day on
/// a 08:00–02:00 time axis: Vardiya (plan) is the light outlined bar, Mesai
/// the solid bar (an open Mesai runs to now). Swipe or ‹ › moves weeks;
/// tapping a name opens that person's Mesai records.
class WeekRoster extends StatefulWidget {
  const WeekRoster({super.key, required this.state, required this.businessDay, this.onOpen, this.now});
  final Json state;
  final String businessDay;
  final void Function(Json employee)? onOpen;
  final DateTime? now;

  @override
  State<WeekRoster> createState() => _WeekRosterState();
}

class _WeekRosterState extends State<WeekRoster> {
  int _weeks = 0;
  static const _from = 8 * 60, _to = 26 * 60;
  // Owner 2026-12-21: two colours: Vardiya (plan) and Mesai (worked).
  static const _plan = Color(0xff3B6EA8), _worked = NohutBrand.green;

  void _move(int by) => setState(() => _weeks = (_weeks + by).clamp(-52, 1));

  int _minuteOf(String day, DateTime t) {
    final hm = hmOf(t);
    final m = int.parse(hm.substring(0, 2)) * 60 + int.parse(hm.substring(3));
    final d = istanbulDayOfInstant(t);
    return m + (d.compareTo(day) > 0 ? 1440 : d.compareTo(day) < 0 ? -1440 : 0);
  }

  int _planMinute(String hm) => int.parse(hm.substring(0, 2)) * 60 + int.parse(hm.substring(3));

  @override
  Widget build(BuildContext context) {
    final now = (widget.now ?? DateTime.now()).toUtc();
    final monday = addDays(weekStartOf(widget.businessDay), _weeks * 7);
    final days = [for (var i = 0; i < 7; i++) addDays(monday, i)];
    final people = asMaps(widget.state['employees']).where((e) => e['active'] == true).toList();
    final plans = sharedSchedule(widget.state, days.first, days.last);
    final work = asMaps(widget.state['shifts']).where((w) => w['voided'] != true &&
        days.contains(istanbulDayOfInstant(DateTime.parse('${w['start']}')))).toList();
    const names = ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'];
    String hours(int m) => '${m ~/ 60}s ${(m % 60).toString().padLeft(2, '0')}dk';
    String dm(String d) => '${d.substring(8)}.${d.substring(5, 7)}';
    final rows = [
      for (final e in people)
        if (plans.any((p) => p['employeeId'] == e['id']) || work.any((w) => w['employeeId'] == e['id'])) e,
    ];

    Widget bar(double width, int a, int b, Color c, String label, {required bool top, Key? key}) {
      final x0 = (a.clamp(_from, _to) - _from) / (_to - _from) * width;
      final x1 = (b.clamp(_from, _to) - _from) / (_to - _from) * width;
      return Positioned(left: x0, width: (x1 - x0).clamp(2.0, width),
        top: top ? 0 : 15, height: 14,
        child: Container(key: key,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(5)),
          child: Text(label, maxLines: 1, overflow: TextOverflow.clip, softWrap: false,
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white))));
    }

    Widget dayLine(String d, int i, double width) {
      final lanes = <Widget>[];
      for (final e in rows) {
        final ps = plans.where((p) => p['employeeId'] == e['id'] && p['date'] == d && p['dayOff'] != true);
        final ws = work.where((w) => w['employeeId'] == e['id'] &&
            istanbulDayOfInstant(DateTime.parse('${w['start']}')) == d);
        final off = plans.any((p) => p['employeeId'] == e['id'] && p['date'] == d && p['dayOff'] == true);
        if (ps.isEmpty && ws.isEmpty && !off) continue;
        // Plan on the upper half, Mesai on the lower half of the person's lane.
        lanes.add(Row(children: [
          SizedBox(width: 78, child: Text('${e['name']}'.split(' ').first, maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
          Expanded(child: SizedBox(height: 30, child: Stack(clipBehavior: Clip.hardEdge, children: [
          if (off) const Positioned(left: 0, top: 0, child: Text('İzinli',
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: _plan))),
          for (final p in ps) () {
            final a = _planMinute('${p['start']}');
            var b = _planMinute('${p['end']}');
            if (b <= a || p['endsNextDay'] == true) b += 1440;
            return bar(width - 78, a, b, _plan, 'V ${p['start']}–${p['end']}', top: true);
          }(),
          for (final w in ws) () {
            final st = DateTime.parse('${w['start']}');
            final en = w['end'] == null ? null : DateTime.parse('${w['end']}');
            final label = 'M ${hmOf(st)}–${en == null ? '…' : hmOf(en)}';
            return bar(width - 78, _minuteOf(d, st), _minuteOf(d, en ?? now),
                en == null ? const Color(0xff2E8B66) : _worked, label,
                top: false, key: ValueKey('roster-bar-${w['id']}'));
          }(),
        ])))]));
        lanes.add(const SizedBox(height: 3));
      }
      final today = d == widget.businessDay;
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 5),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _border))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 72, child: Text('${names[i]} ${dm(d)}',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
              color: today ? NohutBrand.green : null))),
          Expanded(child: Stack(children: [
            Positioned(left: 78, right: 0, top: 0, bottom: 0, child: Row(children: [
              for (var h = 0; h < (_to - _from) ~/ 120; h++) Expanded(child: Container(
                decoration: const BoxDecoration(border: Border(left: BorderSide(color: Color(0xffEEF2EF)))))),
            ])),
            lanes.isEmpty
              ? const SizedBox(height: 18)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lanes),
          ])),
        ]),
      );
    }

    return GestureDetector(
      key: const ValueKey('overview-week-roster'),
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 200) _move(-1);
        if (v < -200) _move(1);
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            IconButton(key: const ValueKey('roster-prev'), tooltip: 'Önceki hafta',
              onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
            Expanded(child: Text('${dm(days.first)} – ${dm(days.last)}'
                '${_weeks == 0 ? ' · bu hafta' : ''}',
              key: const ValueKey('roster-range'), textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800))),
            IconButton(key: const ValueKey('roster-next'), tooltip: 'Sonraki hafta',
              onPressed: _weeks >= 1 ? null : () => _move(1), icon: const Icon(Icons.chevron_right)),
          ]),
          if (rows.isEmpty)
            const Padding(padding: EdgeInsets.all(8),
              child: Text('Bu hafta Vardiya veya Mesai kaydı yok.', style: TextStyle(color: NohutBrand.muted)))
          else ...[
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final e in rows) InkWell(
                key: ValueKey('roster-person-${e['id']}'),
                borderRadius: BorderRadius.circular(20),
                onTap: widget.onOpen == null ? null : () => widget.onOpen!(e),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(20),
                    color: const Color(0xffF5F8F6), border: Border.all(color: _border)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('${e['name']} · ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(hours(work.where((w) => w['employeeId'] == e['id'])
                        .fold<int>(0, (a, w) => a + workMinutes(w))),
                      key: ValueKey('roster-total-${e['id']}'),
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  ]))),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              const SizedBox(width: 72 + 78),
              Expanded(child: Row(children: [
                for (var h = _from; h < _to; h += 120) Expanded(child: Text(
                  '${((h ~/ 60) % 24).toString().padLeft(2, '0')}:00',
                  style: const TextStyle(fontSize: 10, color: NohutBrand.muted))),
              ])),
            ]),
            LayoutBuilder(builder: (context, box) {
              final width = (box.maxWidth - 72).clamp(120.0, 4000.0);
              return Column(children: [for (var i = 0; i < 7; i++) dayLine(days[i], i, width)]);
            }),
            const SizedBox(height: 6),
            Wrap(spacing: 14, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final (c, t) in [(_plan, 'Vardiya (plan)'), (_worked, 'Mesai (çalışılan)')])
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 14, height: 8, decoration: BoxDecoration(color: c,
                    borderRadius: BorderRadius.circular(3))),
                  const SizedBox(width: 5),
                  Text(t, style: const TextStyle(fontSize: 11, color: NohutBrand.muted)),
                ]),
              const Text('Kaydırarak haftalar arasında geçin.',
                style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
            ]),
          ],
        ]),
      ),
    );
  }
}
