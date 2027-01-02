import 'package:flutter/material.dart';
import 'package:nohut_core/kitchen_count.dart' show KitchenDay;

import 'brand.dart';
import 'nohut_ui.dart';
import 'ledger_ui.dart';
import 'customer_accounts.dart';
import 'dashboard_sales.dart';
import 'kitchen_day.dart';
import 'overview_metrics.dart';
import 'platform_net.dart';
import 'service_stats.dart';
import 'pos_logic.dart';
import 'rating_card.dart';
import 'review_customers.dart' show ratingTrendOf;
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

const _border = NohutBrand.line;
const _up = NohutBrand.success;
const _down = NohutBrand.danger;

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
        declarationsComparable(state, shiftDay(businessDay, -1));
    final comparableWeek = !today.hasManualDaily &&
        declarationsComparable(state, shiftDay(businessDay, -7));
    final netAverage = today.estimatedNetAverageCents;
    String moneyOrUnknown(int? value) => value == null ? '—' : formatTry(value);
    double? netChange(int? current, int? previous) =>
        current == null || previous == null ? null : percentChange(current, previous);
    final collected = dayCollections(state, businessDay);
    final before = dayCollections(state, shiftDay(businessDay, -1), untilMinute: minute);
    final kitchen = kitchenDay(state, businessDay);
    final weekBefore = dayCollections(state, shiftDay(businessDay, -7), untilMinute: minute);
    final live = liveOperations(state, businessDay);
    final top = topProducts(state, businessDay);
    final peak = peakHour(state, businessDay);
    final accounts = pickupOpenAccounts(state);
    final accountsCents = accounts.fold<int>(0, (sum, a) => sum + a.dueCents);
    final unpaidToday = dayUnpaid(state, businessDay);
    final month = monthToDateSales(state, businessDay);
    final serviceToday = serviceStats(state, businessDay, businessDay);
    final serviceMonth = serviceStats(state, '${businessDay.substring(0, 8)}01', businessDay);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ChannelTotals(state: state, today: today, yesterday: comparableYesterday ? yesterday : null,
          lastWeek: comparableWeek ? lastWeek : null, businessDay: businessDay),
        const SizedBox(height: 12),
        _Grid(minTileWidth: 210, equalHeight: true, children: [
          // Owner 2026-12-22: how today's money came in, one card in two halves.
          _HalvesCard(keyName: 'cash', onTap: () => onNavigate('payments'),
            note: 'Bugün alınan · Masa ve Gel-Al · iade düşülmüş',
            left: _Half('Kart', Icons.credit_card, formatTry(collected.cardCents), NohutBrand.paid,
              change: percentChange(collected.cardCents, before.cardCents), week: percentChange(collected.cardCents, weekBefore.cardCents)),
            right: _Half('Nakit', Icons.payments_outlined, formatTry(collected.cashCents), _up,
              change: percentChange(collected.cashCents, before.cashCents), week: percentChange(collected.cashCents, weekBefore.cashCents))),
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
        // Give the four production counters their own responsive row instead
        // of making the cash and sales cards as tall as the kitchen card.
        _KitchenCard(kitchen: kitchen, minute: minute, onTap: () => onNavigate('products')),
        if (onEdit != null) ...[
          const SizedBox(height: 12),
          _ReceiptFooterOptions(state: state, edit: onEdit!),
        ],
        const SizedBox(height: 12),
        // Owner 2026-12-21: three money cards next to Bugün Toplam.
        NohutFigures(minWidth: 250, [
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
            value: 'Brüt ${formatTry(month.revenueCents)}',
            second: 'Net ${month.netCents == null ? '—' : formatTry(month.netCents!)}',
            detail: '${month.orders} sipariş · ayın 1\'inden bugüne',
            onTap: () => onNavigate('all-orders'),
          ),
        ]),
        const SizedBox(height: 12),
        // Owner 2026-12-22: how long Masa / Gel-Al orders take.
        NohutFigures(minWidth: 250, [
          _Live(
            key: const ValueKey('overview-delivery-time'),
            icon: Icons.timer_outlined,
            label: 'Ortalama Teslim Süresi',
            value: minutesText(serviceToday.deliveryMinutes),
            detail: 'Siparişten teslime · bu ay ${minutesText(serviceMonth.deliveryMinutes)} (${serviceMonth.deliveryOrders})',
            onTap: () => onNavigate('all-orders'),
          ),
          _Live(
            key: const ValueKey('overview-stay-time'),
            icon: Icons.hourglass_bottom_outlined,
            label: 'Masada Ortalama Kalma',
            value: minutesText(serviceToday.stayMinutes),
            detail: 'Siparişten masa kapanana · bu ay ${minutesText(serviceMonth.stayMinutes)} (${serviceMonth.stayOrders})',
            onTap: () => onNavigate('tables'),
          ),
          _Live(
            key: const ValueKey('overview-busiest-table'),
            icon: Icons.table_bar_outlined,
            label: 'En Çok Sipariş Alan Masa · Bu Ay',
            value: serviceMonth.tables.isEmpty ? '—'
                : '${serviceMonth.tables.first.table} · ${serviceMonth.tables.first.orders} sipariş',
            detail: serviceMonth.tables.isEmpty ? 'Bu ay masa siparişi yok'
                : serviceMonth.tables.length == 1 ? formatTry(serviceMonth.tables.first.cents)
                : serviceMonth.tables.skip(1).map((t) => '${t.table}: ${t.orders}').join(' · '),
            onTap: () => showDialog<void>(context: context,
              builder: (_) => _TablesDialog(month: serviceMonth, today: serviceToday)),
          ),
        ]),
        const SizedBox(height: 12),
        // Owner 2026-12-24: our stars, up or down and by how much.
        if (ratingTrendOf(state, now ?? DateTime.now()) case final trend when trend.now.stars != null) ...[
          RatingCard(trend: trend, onTap: () => onNavigate('reviews')),
          const SizedBox(height: 12),
        ],
        if (onlineWarning != null) ...[
          _Notice(text: onlineWarning!),
          const SizedBox(height: 12),
        ],
        // Owner 2026-12-22: Şu An comes before Vardiya and Personel Özeti.
        const _SectionLabel('Şu An'),
        const SizedBox(height: 8),
        NohutFigures(minWidth: 260, [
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
        ]),
        const SizedBox(height: 12),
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
          _ChannelMix(state: state, businessDay: businessDay, today: today),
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
  Widget build(BuildContext context) => Text(trUpper(text),
    style: Ledger.caps);
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => NohutNote(text, title: 'Online satış verileri eksik olabilir');
}

/// Yesterday, and the same weekday of last week, both until this hour.
class _Deltas extends StatelessWidget {
  const _Deltas(this.day, this.week, {this.today = true});
  /// False: a whole earlier day, compared with whole days.
  final bool today;
  final double? day, week;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 10, runSpacing: 2, children: [
    Tooltip(message: today ? 'Dün aynı saate kadar' : 'Bir önceki gün', child: _Delta(today ? 'Dün' : 'Önceki gün', day)),
    Tooltip(message: today ? 'Geçen hafta aynı gün, aynı saate kadar' : 'Geçen hafta aynı gün', child: _Delta('Geçen hafta', week)),
  ]);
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
    return FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: TextStyle(fontSize: 12, color: muted)),
        Icon(flat ? Icons.remove : value > 0
            ? Icons.arrow_upward : Icons.arrow_downward,
          size: 13, color: color),
        Text('%${value.abs().toStringAsFixed(0)}', style: TextStyle(
          fontSize: 12, fontWeight: FontWeight.w800, color: color)),
      ],
    ));
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({
    required this.icon,
    required this.label,
    required this.value,
    this.yesterday,
    this.lastWeek,
  });
  final IconData icon;
  final String label, value;
  final double? yesterday, lastWeek;

  @override
  Widget build(BuildContext context) => NohutFigure(icon: icon, label: label, value: value,
    valueKey: ValueKey('overview-kpi-$label'),
    footer: Wrap(spacing: 12, children: [
      Tooltip(message: 'Dün aynı saate kadar', child: _Delta('Dün', yesterday)),
      Tooltip(message: 'Geçen hafta aynı gün, aynı saate kadar', child: _Delta('Geçen hafta', lastWeek)),
    ]));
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
      decoration: BoxDecoration(color: heading ? NohutBrand.fill
        : total ? NohutBrand.successSoft : Colors.white),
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
    this.second,
  });
  final IconData icon;
  final String label, value, detail;
  final String? second;
  final VoidCallback onTap;
  final bool alert;

  @override
  Widget build(BuildContext context) => NohutFigure(icon: icon, label: label, value: value, second: second,
    foot: detail, onTap: onTap, alert: alert, color: alert ? NohutBrand.info : null);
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
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: _border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(child: Text(title, style: Ledger.title(19))),
          ?trailing,
        ]),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

/// Owner 2026-12-21: imported Yemeksepeti / Migros days must be visible in
/// Genel Bakış, so the channel mix can show today, this week or this month
/// (summed day by day exactly like [daySales]).
enum _MixPeriod { today, week, month }

class _ChannelMix extends StatefulWidget {
  const _ChannelMix({required this.state, required this.businessDay, required this.today});
  final Json state;
  final String businessDay;
  final DaySales today;

  @override
  State<_ChannelMix> createState() => _ChannelMixState();
}

class _ChannelMixState extends State<_ChannelMix> {
  _MixPeriod period = _MixPeriod.month;

  ({Map<String, int> cents, Map<String, int> orders, Set<String> uncounted}) _sum() {
    if (period == _MixPeriod.today) {
      return (cents: widget.today.channelCents, orders: widget.today.channelOrders,
        uncounted: {for (final p in widget.today.deliveryEstimates) if (!p.orderCountKnown) p.source});
    }
    final day = DateTime.parse(widget.businessDay);
    final first = period == _MixPeriod.week
        ? DateTime.utc(day.year, day.month, day.day - day.weekday + 1)
        : DateTime.utc(day.year, day.month, 1);
    final cents = {for (final c in overviewChannels) c: 0};
    final orders = {for (final c in overviewChannels) c: 0};
    final uncounted = <String>{};
    for (var d = first; !d.isAfter(DateTime.utc(day.year, day.month, day.day));
        d = DateTime.utc(d.year, d.month, d.day + 1)) {
      final key = d.toIso8601String().substring(0, 10);
      final s = key == widget.businessDay ? widget.today : daySales(widget.state, key);
      for (final c in overviewChannels) {
        cents[c] = cents[c]! + (s.channelCents[c] ?? 0);
        orders[c] = orders[c]! + (s.channelOrders[c] ?? 0);
      }
      for (final p in s.deliveryEstimates) {
        if (!p.orderCountKnown) uncounted.add(p.source);
      }
    }
    return (cents: cents, orders: orders, uncounted: uncounted);
  }

  @override
  Widget build(BuildContext context) {
    final sum = _sum();
    final total = sum.cents.values.fold<int>(0, (a, b) => a + b);
    final channels = [
      for (final c in overviewChannels)
        if ((sum.orders[c] ?? 0) > 0 || (sum.cents[c] ?? 0) > 0) c,
    ];
    const labels = {_MixPeriod.today: 'Bugün', _MixPeriod.week: 'Bu Hafta', _MixPeriod.month: 'Bu Ay'};
    return _Panel(
      title: 'Kanal Dağılımı',
      trailing: Text(formatTry(total), key: const ValueKey('channel-mix-total'),
        style: const TextStyle(fontWeight: FontWeight.w800, color: NohutBrand.green)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(spacing: 6, children: [
            for (final p in _MixPeriod.values)
              InkWell(
                key: ValueKey('channel-mix-${p.name}'),
                borderRadius: BorderRadius.circular(20),
                onTap: () => setState(() => period = p),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(20),
                    color: period == p ? NohutBrand.green : Colors.white,
                    border: Border.all(color: NohutBrand.green.withValues(alpha: .25))),
                  child: Text(labels[p]!, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12,
                    color: period == p ? Colors.white : NohutBrand.green)))),
          ]),
          const SizedBox(height: 10),
          if (total <= 0)
            Text('${labels[period]} henüz satış yok.',
              style: const TextStyle(color: NohutBrand.muted))
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 12,
                child: Row(children: [
                  for (final c in channels)
                    Expanded(
                      flex: ((sum.cents[c]! * 1000) / total).round().clamp(1, 1000),
                      child: Container(color: _channelColors[c]),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 10),
            for (final c in channels)
              Padding(
                key: ValueKey('channel-mix-row-$c'),
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Container(width: 10, height: 10,
                    decoration: BoxDecoration(
                      color: _channelColors[c],
                      borderRadius: BorderRadius.circular(3))),
                  const SizedBox(width: 8),
                  Expanded(child: Text(c, style: const TextStyle(
                    fontWeight: FontWeight.w600))),
                  Text(sum.uncounted.contains(c)
                    ? 'Adet —' : '${sum.orders[c]} sipariş',
                    style: const TextStyle(fontSize: 12,
                      color: NohutBrand.muted)),
                  SizedBox(
                    width: 48,
                    child: Text(
                      '%${(sum.cents[c]! * 100 / total).toStringAsFixed(0)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 12,
                        color: NohutBrand.muted)),
                  ),
                  SizedBox(
                    width: 96,
                    child: Text(formatTry(sum.cents[c]!),
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            const SizedBox(height: 4),
            const Text('Masa ve Gel-Al tahsilat, online teslim edilen; '
              'Yemeksepeti / Migros aktarılan raporlardan.',
              style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
          ],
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
            color: NohutBrand.fill,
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
                                backgroundColor: NohutBrand.fill,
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
  const _ChannelTotals({required this.state, required this.today, required this.businessDay, this.yesterday, this.lastWeek});
  final Json state;
  final DaySales today;
  final DaySales? yesterday, lastWeek;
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
        net: today.estimatedNetRevenueCents,
        orders: today.orderCountComplete ? today.orders : null,
        change: vs(total, y?.revenueCents),
        weekChange: vs(total, lastWeek?.revenueCents),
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
          week: vs(masa, lastWeek?.channelCents['Masa']),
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
          week: vs(gelAl, lastWeek?.channelCents['Gel-Al']),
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
          week: vs(online, lastWeek?.onlineGrossCents),
        ),
      ];
      if (wide) {
        return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 13, child: totalTile),
            const SizedBox(width: 12),
            Expanded(flex: 31, child: _ChannelsCard(tiles: tiles)),
          ]),
        );
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        totalTile,
        const SizedBox(height: 12),
        _ChannelsCard(tiles: tiles, column: box.maxWidth < 600),
      ]);
    });
  }
}

/// Masa | Gel-Al | Online in one card (owner 2026-12-24).
class _ChannelsCard extends StatelessWidget {
  const _ChannelsCard({required this.tiles, this.column = false});
  final List<Widget> tiles;
  final bool column;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: _border)),
    padding: EdgeInsets.symmetric(horizontal: column ? 0 : 4, vertical: column ? 0 : 14),
    child: column
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, t) in tiles.indexed) ...[
          if (i > 0) const Divider(height: 1, color: _border), Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: t)]])
      : IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, t) in tiles.indexed) ...[
          if (i > 0) Container(width: 1, color: _border), Expanded(child: t)]])),
  );
}

class _Half {
  const _Half(this.name, this.icon, this.value, this.color, {this.unit, this.change, this.week});
  final String name, value;
  final IconData icon;
  final Color color;
  final String? unit;
  final double? change, week;
}

/// Two numbers of today in one card: Kart | Nakit, Falafel | Dürüm.
class _HalvesCard extends StatelessWidget {
  const _HalvesCard({required this.keyName, required this.left, required this.right, required this.note, required this.onTap, this.head, this.today = true, this.extraLeft, this.extraRight});
  final bool today;
  final String keyName, note;
  /// Above the two halves.
  final Widget? head;
  final _Half left, right;
  final _Half? extraLeft, extraRight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Widget half(_Half h) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.start, children: [
        Row(children: [
          Icon(h.icon, size: 18, color: h.color),
          const SizedBox(width: 7),
          Expanded(child: Text(trUpper(h.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: Ledger.caps)),
        ]),
        const SizedBox(height: 8),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Text(h.value, key: ValueKey(keyName == 'cash' ? 'overview-collected-${h.name}' : 'overview-$keyName-${h.name}'),
              style: Ledger.figure(24, color: h.color)),
            if (h.unit != null) Text(' ${h.unit}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: NohutBrand.muted)),
          ])),
        const SizedBox(height: 3),
        _Deltas(h.change, h.week, today: today),
      ]),
    );
    Widget metricRow(List<_Half> metrics) => IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, metric) in metrics.indexed) ...[
          if (i > 0) Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 14), color: _border),
          half(metric),
        ],
      ]),
    );
    final additional = extraLeft != null && extraRight != null;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: ValueKey('overview-$keyName-card'),
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: _border)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            ?head,
            if (head != null) const SizedBox(height: 12),
            if (additional)
              LayoutBuilder(builder: (context, box) {
                if (box.maxWidth >= 700) {
                  return metricRow([left, right, extraLeft!, extraRight!]);
                }
                return Column(children: [
                  metricRow([left, right]),
                  const Divider(height: 24, color: _border),
                  metricRow([extraLeft!, extraRight!]),
                ]);
              })
            else
              metricRow([left, right]),
            const SizedBox(height: 12),
            Tooltip(message: note, child: Text(note, maxLines: additional ? 2 : 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: NohutBrand.muted))),
          ]),
        ),
      ),
    );
  }
}

/// The owner can change only the two receipt footer options from Genel Bakış.
class _ReceiptFooterOptions extends StatelessWidget {
  const _ReceiptFooterOptions({required this.state, required this.edit});
  final Json state;
  final bool Function(void Function(Json state)) edit;

  @override
  Widget build(BuildContext context) {
    final settings = state['settings'] as Map? ?? const {};
    void save(String key, bool value) {
      edit((db) => (db.putIfAbsent('settings', () => <String, dynamic>{}) as Map)[key] = value);
    }
    Widget option(String key, String label, IconData icon, bool value) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: NohutBrand.green),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(width: 6),
        Switch.adaptive(
          key: ValueKey(key), value: value, onChanged: (v) => save(key, v),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _border)),
      child: Wrap(
        spacing: 22, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('Fiş altı', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          option('receiptReviewQr', 'Google Değerlendirme', Icons.star_outline, settings['receiptReviewQr'] != false),
          option('receiptDirectOrderQr', 'Doğrudan Sipariş', Icons.chat_bubble_outline, settings['receiptDirectOrderQr'] == true),
        ],
      ),
    );
  }
}

/// Falafel, Dürüm, Porsiyon and Fatte of today and the seven days before.
class _KitchenCard extends StatefulWidget {
  const _KitchenCard({required this.kitchen, required this.minute, required this.onTap});
  final KitchenDay kitchen;
  final int minute;
  final VoidCallback onTap;
  @override
  State<_KitchenCard> createState() => _KitchenCardState();
}

class _KitchenCardState extends State<_KitchenCard> {
  int back = 0;
  void _move(int by) => setState(() => back = (back + by).clamp(0, KitchenDay.daysBack));

  @override
  Widget build(BuildContext context) {
    final k = widget.kitchen, day = shiftDay(k.day, -back), at = k.on(day);
    // Today until this minute, an earlier day as a whole.
    final (bf, bw) = _other(back == 0 ? k.yesterday(widget.minute) : null, k, shiftDay(day, -1));
    final (wf, ww) = _other(back == 0 ? k.weekAgo(widget.minute) : null, k, shiftDay(day, -7));
    final falafel = at?.falafel ?? 0, wraps = at?.wraps ?? 0, of = at?.onlineFalafel ?? 0, ow = at?.onlineWraps ?? 0;
    final dishes = k.dishes, dn = dishes?.on(day);
    final dy = dishes?.on(shiftDay(day, -1)), dw = dishes?.on(shiftDay(day, -7));
    final db = back == 0 ? dishes?.yesterday(widget.minute) : null;
    final dl = back == 0 ? dishes?.weekAgo(widget.minute) : null;
    double? change(int? n, int? b) => n == null || b == null ? null : percentChange(n, b);
    final op = dn?.onlinePortions ?? 0, ot = dn?.onlineFatte ?? 0;
    Widget arrow(String key, String tip, IconData icon, VoidCallback? go) => SizedBox(width: 30, height: 30, child: IconButton(
      key: ValueKey(key), tooltip: tip, padding: EdgeInsets.zero, iconSize: 20, onPressed: go, icon: Icon(icon)));
    return GestureDetector(
      onHorizontalDragEnd: (d) { final v = d.primaryVelocity ?? 0; if (v.abs() > 200) _move(v > 0 ? 1 : -1); },
      child: _HalvesCard(keyName: 'kitchen', onTap: widget.onTap, today: back == 0,
        head: Row(children: [
          const Expanded(child: Text('Hazırlanan ürünler', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
          const SizedBox(width: 8),
          Flexible(child: Text(switch (back) { 0 => 'Bugün', 1 => 'Dün', _ => _dayName(day) }, key: const ValueKey('overview-kitchen-day'),
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: NohutBrand.green))),
          arrow('overview-kitchen-prev', 'Önceki gün', Icons.chevron_left, back < KitchenDay.daysBack ? () => _move(1) : null),
          arrow('overview-kitchen-next', 'Sonraki gün', Icons.chevron_right, back > 0 ? () => _move(-1) : null),
        ]),
        note: [
          of + ow + op + ot == 0 ? '${back == 0 ? 'Bugün hazırlanan' : 'Hazırlanan'} · online dahil' : 'Online: $of falafel, $ow dürüm, $op porsiyon, $ot fatte',
          if (back == 0 && k.unlinked > 0) '${k.unlinked} online ürün eşleşmedi',
          if (back == 0 && k.unknown.isNotEmpty) 'sayısı bilinmiyor: ${k.unknown.join(', ')}',
        ].join(' · '),
        left: _Half('Falafel', Icons.bubble_chart_outlined, '$falafel', NohutBrand.green, unit: 'adet',
          change: percentChange(falafel, bf), week: percentChange(falafel, wf)),
        right: _Half('Dürüm', Icons.kebab_dining_outlined, '$wraps', const Color(0xff9B6F24), unit: 'adet',
          change: percentChange(wraps, bw), week: percentChange(wraps, ww)),
        extraLeft: _Half('Porsiyon', Icons.restaurant_outlined, dn == null ? '—' : '${dn.portions}', NohutBrand.green, unit: 'adet',
          change: change(dn?.portions, db?.portions ?? dy?.portions), week: change(dn?.portions, dl?.portions ?? dw?.portions)),
        extraRight: _Half('Fatte', Icons.rice_bowl_outlined, dn == null ? '—' : '${dn.fatte}', const Color(0xff9B6F24), unit: 'adet',
          change: change(dn?.fatte, db?.fatte ?? dy?.fatte), week: change(dn?.fatte, dl?.fatte ?? dw?.fatte))));
  }

  static (int, int) _other(({int falafel, int wraps})? until, KitchenDay k, String day) {
    if (until != null) return (until.falafel, until.wraps);
    final d = k.on(day);
    return (d?.falafel ?? 0, d?.wraps ?? 0);
  }

  /// "Sal 22 Ara".
  static String _dayName(String day) {
    final d = DateTime.parse(day);
    return '${const ['Pzt', 'Sal', 'Çar', 'Per', 'Cum', 'Cmt', 'Paz'][d.weekday - 1]} ${d.day} '
      '${const ['Oca', 'Şub', 'Mar', 'Nis', 'May', 'Haz', 'Tem', 'Ağu', 'Eyl', 'Eki', 'Kas', 'Ara'][d.month - 1]}';
  }
}

/// Orders and money per Masa this month, busiest first.
class _TablesDialog extends StatelessWidget {
  const _TablesDialog({required this.month, required this.today});
  final ServiceStats month, today;

  @override
  Widget build(BuildContext context) {
    final most = month.tables.isEmpty ? 1 : month.tables.first.orders;
    return AlertDialog(
      title: const Text('Masalar · Bu Ay'),
      content: SizedBox(width: 460, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (month.tables.isEmpty) const Text('Bu ay masa siparişi yok.'),
        for (final t in month.tables) Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(children: [
            SizedBox(width: 64, child: Text(t.table, style: const TextStyle(fontWeight: FontWeight.w800))),
            Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(
              minHeight: 12, value: t.orders / most, color: NohutBrand.green, backgroundColor: NohutBrand.fill))),
            const SizedBox(width: 12),
            SizedBox(width: 170, child: Text('${t.orders} sipariş · ${formatTry(t.cents)}', textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w700))),
          ]),
        ),
        if (today.tables.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          'Bugün: ${today.tables.map((t) => '${t.table} ${t.orders}').join(' · ')}',
          style: const TextStyle(color: NohutBrand.muted, fontSize: 12.5))),
      ])),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat'))],
    );
  }
}

class _TotalTile extends StatelessWidget {
  const _TotalTile({required this.total, required this.net, required this.orders, required this.change,
    required this.weekChange, required this.parts});
  final int total;
  /// After platform deductions and refunds; null when a rate is missing.
  final int? net, orders;
  final double? change, weekChange;
  final List<(Color, int)> parts;

  Widget _amount(String label, String value, String keyName, Color color) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xffBFD6C8))),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value,
          key: ValueKey(keyName), style: Ledger.figure(32, color: color))),
      ]);

  @override
  Widget build(BuildContext context) {
    final sum = parts.fold<int>(0, (n, p) => n + p.$2);
    return Container(
      key: const ValueKey('overview-channel-Toplam'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(color: NohutBrand.green, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        // A large Dün change must not push the narrow 1280 tile over its
        // edge (CI 2026-12-19): the label ellipsizes, the delta scales down.
        Row(children: [
          const Expanded(child: Text('BUGÜN TOPLAM', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, letterSpacing: 1.4, fontWeight: FontWeight.w800, color: Color(0xffE2C47E)))),
          if (change != null || weekChange != null) ...[
            const SizedBox(width: 8),
            Flexible(flex: 2, child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (change != null) Tooltip(message: 'Dün aynı saate kadar', child: _Delta('Dün', change, onDark: true)),
                  if (change != null && weekChange != null) const SizedBox(width: 10),
                  if (weekChange != null) Tooltip(message: 'Geçen hafta aynı gün, aynı saate kadar',
                    child: _Delta('Geçen hafta', weekChange, onDark: true)),
                ]))),
          ],
        ]),
        const SizedBox(height: 10),
        // Owner 2026-12-22: one card with Brüt and Net instead of two.
        Row(children: [
          Expanded(child: _amount('Brüt', formatTry(total), 'overview-total', Colors.white)),
          Container(width: 1, height: 46, margin: const EdgeInsets.symmetric(horizontal: 12), color: const Color(0x40FFFFFF)),
          Expanded(child: _amount('Net · tahmini', net == null ? '—' : formatTry(net!), 'overview-net', const Color(0xffE2C47E))),
        ]),
        const SizedBox(height: 4),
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
    this.week,
  });
  final String keyName, title, caption, detail;
  final Color color;
  final IconData icon;
  final int cents;
  final double share;
  final double? change, week;

  @override
  Widget build(BuildContext context) {
    final ink = color == NohutBrand.gold ? const Color(0xff9B6F24) : color;
    return Padding(
      key: ValueKey('overview-channel-$keyName'),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Row(children: [
          Icon(icon, size: 18, color: ink),
          const SizedBox(width: 7),
          Expanded(child: Text(trUpper(title), maxLines: 1, overflow: TextOverflow.ellipsis, style: Ledger.caps)),
          Tooltip(message: 'Bugünkü brüt içindeki payı', child: Text('%${(share * 100).round()}',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: NohutBrand.muted))),
        ]),
        Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: NohutBrand.muted)),
        const SizedBox(height: 10),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(formatTry(cents), style: Ledger.figure(26, color: ink))),
        const SizedBox(height: 4),
        Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: NohutBrand.muted)),
        const SizedBox(height: 6),
        _Deltas(change, week),
      ]),
    );
  }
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
  // Owner 2026-12-21: two colours: Vardiya (plan, gold) and Mesai (worked, green).
  static const _plan = NohutBrand.gold, _worked = NohutBrand.success;
  static const _label = 64.0, _name = 84.0;

  void _move(int by) => setState(() => _weeks = (_weeks + by).clamp(-52, 1));

  int _minuteOf(String day, DateTime t) {
    final hm = hmOf(t);
    final m = int.parse(hm.substring(0, 2)) * 60 + int.parse(hm.substring(3));
    final d = istanbulDayOfInstant(t);
    return m + (d.compareTo(day) > 0 ? 1440 : d.compareTo(day) < 0 ? -1440 : 0);
  }

  int _planMinute(String hm) => int.parse(hm.substring(0, 2)) * 60 + int.parse(hm.substring(3));

  int _planLength(Json p) {
    final a = _planMinute('${p['start']}');
    var b = _planMinute('${p['end']}');
    if (b <= a || p['endsNextDay'] == true) b += 1440;
    return b - a;
  }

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
    int workedOf(Json e) => work.where((w) => w['employeeId'] == e['id'])
        .fold<int>(0, (a, w) => a + (w['end'] == null
            ? now.difference(DateTime.parse('${w['start']}')).inMinutes.clamp(0, 1440)
            : workMinutes(w)));
    int plannedOf(Json e) => plans.where((p) => p['employeeId'] == e['id'] && p['dayOff'] != true)
        .fold<int>(0, (a, p) => a + _planLength(p));
    final teamWorked = rows.fold<int>(0, (a, e) => a + workedOf(e));
    final teamPlanned = rows.fold<int>(0, (a, e) => a + plannedOf(e));
    final open = work.where((w) => w['end'] == null).length;

    Widget bar(double width, int a, int b, String label, {required bool plan, bool live = false, Key? key}) {
      final x0 = (a.clamp(_from, _to) - _from) / (_to - _from) * width;
      final x1 = (b.clamp(_from, _to) - _from) / (_to - _from) * width;
      return Positioned(left: x0, width: (x1 - x0).clamp(3.0, width),
        top: plan ? 1 : 17, height: plan ? 14 : 17,
        child: Container(key: key,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          alignment: Alignment.centerLeft,
          decoration: plan
            ? BoxDecoration(color: _plan.withValues(alpha: .18),
                border: Border.all(color: _plan, width: 1.2),
                borderRadius: BorderRadius.circular(6))
            : BoxDecoration(borderRadius: BorderRadius.circular(8),
                gradient: LinearGradient(colors: live
                    ? const [NohutBrand.success, Color(0xff57B88A)]
                    : const [NohutBrand.green, _worked]),
                boxShadow: const [BoxShadow(color: Color(0x22123B2D), blurRadius: 4, offset: Offset(0, 2))]),
          child: Text(label, maxLines: 1, overflow: TextOverflow.clip, softWrap: false,
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
              color: plan ? NohutBrand.warning : Colors.white))));
    }

    Widget grid({bool today = false}) => Row(children: [
      for (var h = 0; h < (_to - _from) ~/ 120; h++) Expanded(child: Container(
        decoration: BoxDecoration(
          color: h.isEven ? const Color(0x07123B2D) : null,
          border: const Border(left: BorderSide(color: NohutBrand.lineSoft))))),
    ]);

    Widget dayLine(String d, int i, double width) {
      final lanes = <Widget>[];
      final today = d == istanbulDayOfInstant(now);
      for (final e in rows) {
        final ps = plans.where((p) => p['employeeId'] == e['id'] && p['date'] == d && p['dayOff'] != true);
        final ws = work.where((w) => w['employeeId'] == e['id'] &&
            istanbulDayOfInstant(DateTime.parse('${w['start']}')) == d);
        final off = plans.any((p) => p['employeeId'] == e['id'] && p['date'] == d && p['dayOff'] == true);
        if (ps.isEmpty && ws.isEmpty && !off) continue;
        // Plan on the upper half, Mesai on the lower half of the person's lane.
        lanes.add(Row(children: [
          SizedBox(width: _name, child: Row(children: [
            nohutAvatar(e, size: 20),
            const SizedBox(width: 5),
            Expanded(child: Text('${e['name']}'.split(' ').first, maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: NohutBrand.ink))),
          ])),
          Expanded(child: SizedBox(height: 36, child: Stack(clipBehavior: Clip.hardEdge, children: [
            if (off) Positioned(left: 0, top: 1, child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(color: _plan.withValues(alpha: .15), borderRadius: BorderRadius.circular(6)),
              child: const Text('İzinli', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: NohutBrand.warning)))),
            for (final p in ps) () {
              final a = _planMinute('${p['start']}');
              return bar(width - _name, a, a + _planLength(p), 'Vardiya ${p['start']}–${p['end']}', plan: true);
            }(),
            for (final w in ws) () {
              final st = DateTime.parse('${w['start']}');
              final en = w['end'] == null ? null : DateTime.parse('${w['end']}');
              final label = 'Mesai ${hmOf(st)}–${en == null ? 'şimdi' : hmOf(en)}';
              return bar(width - _name, _minuteOf(d, st), _minuteOf(d, en ?? now), label,
                  plan: false, live: en == null, key: ValueKey('roster-bar-${w['id']}'));
            }(),
          ])))]));
      }
      final nowX = today ? (_minuteOf(d, now).clamp(_from, _to) - _from) / (_to - _from) * (width - _name) : null;
      return Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
        decoration: BoxDecoration(
          color: today ? const Color(0xffFBF6EA) : (i.isEven ? NohutBrand.fill : Colors.white),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: today ? NohutBrand.gold : NohutBrand.lineSoft)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: _label, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(names[i], style: TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 14,
              color: today ? NohutBrand.warning : NohutBrand.green)),
            Text(dm(d), style: const TextStyle(fontSize: 10, color: NohutBrand.muted)),
            if (today) const Text('Bugün', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: NohutBrand.warning)),
          ])),
          Expanded(child: Stack(children: [
            Positioned(left: _name, right: 0, top: 0, bottom: 0, child: grid()),
            lanes.isEmpty
              ? const SizedBox(height: 22, child: Padding(padding: EdgeInsets.only(left: _name + 6, top: 4),
                  child: Text('—', style: TextStyle(color: NohutBrand.faint))))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lanes),
            if (nowX != null) Positioned(left: _name + nowX - 1, top: 0, bottom: 0,
              child: Container(width: 2, color: NohutBrand.danger)),
          ])),
        ]),
      );
    }

    Widget stat(String label, String value, {Key? key}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, key: key, style: const TextStyle(color: Colors.white, fontSize: 18,
          fontFamily: NohutBrand.headingFont)),
        Text(label, style: const TextStyle(color: Color(0xffD9CBA8), fontSize: 11, fontWeight: FontWeight.w600)),
      ]);

    return GestureDetector(
      key: const ValueKey('overview-week-roster'),
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 200) _move(-1);
        if (v < -200) _move(1);
      },
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _border),
          boxShadow: const [BoxShadow(color: Color(0x14123B2D), blurRadius: 18, offset: Offset(0, 6))]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Branded header: deep Nohut green with gold accents.
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
            decoration: const BoxDecoration(gradient: LinearGradient(
              colors: [NohutBrand.green, NohutBrand.greenLight],
              begin: Alignment.topLeft, end: Alignment.bottomRight)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Container(padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(color: NohutBrand.gold.withValues(alpha: .2),
                    borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.calendar_view_week_rounded, color: NohutBrand.gold, size: 20)),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Vardiya & Mesai', style: TextStyle(color: Colors.white,
                    fontFamily: NohutBrand.headingFont, fontSize: 18)),
                  Text('${dm(days.first)} – ${dm(days.last)}${_weeks == 0 ? ' · bu hafta' : ''}',
                    key: const ValueKey('roster-range'),
                    style: const TextStyle(color: Color(0xffD9CBA8), fontSize: 12, fontWeight: FontWeight.w700)),
                ])),
                IconButton(key: const ValueKey('roster-prev'), tooltip: 'Önceki hafta',
                  color: Colors.white, onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
                if (_weeks != 0) TextButton(onPressed: () => setState(() => _weeks = 0),
                  style: TextButton.styleFrom(foregroundColor: NohutBrand.gold),
                  child: const Text('Bu hafta')),
                IconButton(key: const ValueKey('roster-next'), tooltip: 'Sonraki hafta',
                  color: Colors.white, disabledColor: Colors.white24,
                  onPressed: _weeks >= 1 ? null : () => _move(1), icon: const Icon(Icons.chevron_right)),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 28, runSpacing: 8, children: [
                stat('Ekip Mesai', hours(teamWorked), key: const ValueKey('roster-team-worked')),
                stat('Planlanan Vardiya', hours(teamPlanned)),
                stat('Personel', '${rows.length}'),
                if (open > 0) stat('Şu an çalışan', '$open'),
              ]),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: rows.isEmpty
              ? const Padding(padding: EdgeInsets.all(8),
                  child: Text('Bu hafta Vardiya veya Mesai kaydı yok.', style: TextStyle(color: NohutBrand.muted)))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Wrap(spacing: 10, runSpacing: 8, children: [
                  for (final e in rows) () {
                    final worked = workedOf(e), planned = plannedOf(e);
                    final ratio = planned == 0 ? null : (worked / planned).clamp(0.0, 1.0);
                    return InkWell(
                      key: ValueKey('roster-person-${e['id']}'),
                      borderRadius: BorderRadius.circular(14),
                      onTap: widget.onOpen == null ? null : () => widget.onOpen!(e),
                      child: Container(
                        width: 230,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14),
                          color: NohutBrand.cream, border: Border.all(color: const Color(0xffE7E0CC))),
                        child: Row(children: [
                          nohutAvatar(e),
                          const SizedBox(width: 10),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${e['name']}', maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w800, color: NohutBrand.ink)),
                            Wrap(crossAxisAlignment: WrapCrossAlignment.end, children: [
                              Text(hours(worked), key: ValueKey('roster-total-${e['id']}'),
                                style: const TextStyle(fontWeight: FontWeight.w800, color: NohutBrand.green)),
                              Text(planned == 0 ? ' Mesai' : ' / ${hours(planned)} plan',
                                style: const TextStyle(fontSize: 11, color: NohutBrand.muted)),
                            ]),
                            if (ratio != null) Padding(padding: const EdgeInsets.only(top: 4),
                              child: ClipRRect(borderRadius: BorderRadius.circular(4),
                                child: LinearProgressIndicator(value: ratio, minHeight: 5,
                                  color: NohutBrand.green, backgroundColor: _plan.withValues(alpha: .25)))),
                          ])),
                          if (widget.onOpen != null) const Icon(Icons.chevron_right, size: 18, color: NohutBrand.muted),
                        ]),
                      ));
                  }(),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  const SizedBox(width: _label + _name + 12),
                  Expanded(child: Row(children: [
                    for (var h = _from; h < _to; h += 120) Expanded(child: Text(
                      '${((h ~/ 60) % 24).toString().padLeft(2, '0')}:00',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: NohutBrand.muted))),
                  ])),
                ]),
                LayoutBuilder(builder: (context, box) {
                  final width = (box.maxWidth - _label - 12).clamp(140.0, 4000.0);
                  return Column(children: [for (var i = 0; i < 7; i++) dayLine(days[i], i, width)]);
                }),
                const SizedBox(height: 10),
                Wrap(spacing: 16, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 18, height: 10, decoration: BoxDecoration(
                      color: _plan.withValues(alpha: .18), border: Border.all(color: _plan),
                      borderRadius: BorderRadius.circular(4))),
                    const SizedBox(width: 5),
                    const Text('Vardiya (plan)', style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
                  ]),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 18, height: 10, decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [NohutBrand.green, _worked]),
                      borderRadius: BorderRadius.circular(4))),
                    const SizedBox(width: 5),
                    const Text('Mesai (çalışılan)', style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
                  ]),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(width: 2, height: 12, color: NohutBrand.danger),
                    const SizedBox(width: 5),
                    const Text('Şu an', style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
                  ]),
                  const Text('Kaydırarak haftalar arasında geçin.',
                    style: TextStyle(fontSize: 11, color: NohutBrand.muted)),
                ]),
              ]),
          ),
        ]),
      ),
    );
  }
}

