import 'package:flutter/material.dart';

import 'brand.dart';
import 'customer_accounts.dart';
import 'dashboard_sales.dart';
import 'overview_metrics.dart';
import 'order_reporting.dart';
import 'pos_logic.dart';
import 'trendyol_go_readonly.dart';

const _channelColors = <String, Color>{
  'Masa': Color(0xff184C3A),
  'Gel-Al': Color(0xff4D7C6D),
  'Trendyol Go': Color(0xffF27A1A),
  'Yemeksepeti': Color(0xffE91E63),
  'Migros Yemek': Color(0xffEF642B),
};


/// Genel Bakış: command centre. One hero number with its trend, what needs
/// attention right now, live operations, and where the sales come from.
class OverviewPanel extends StatelessWidget {
  const OverviewPanel({
    super.key,
    required this.state,
    required this.businessDay,
    required this.onNavigate,
    this.onNewOrder,
    this.onlineWarning,
    this.now,
  });

  final Json state;
  final String businessDay;
  final ValueChanged<String> onNavigate;
  final VoidCallback? onNewOrder;
  final String? onlineWarning;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final clock = now ?? DateTime.now();
    final minute = istanbulMinuteOfDay(clock);
    final today = daySales(state, businessDay);
    final yesterday = daySales(state, shiftDay(businessDay, -1),
      untilMinute: minute);
    final lastWeek = daySales(state, shiftDay(businessDay, -7),
      untilMinute: minute);
    final collected = dayCollections(state, businessDay);
    final live = liveOperations(state, businessDay);
    final top = topProducts(state, businessDay);
    final peak = peakHour(state, businessDay);
    final accounts = pickupOpenAccounts(state);
    final hourly = hourlyOrderCounts(
      [...asMaps(state['orders']).where((o) => o['source'] != 'Trendyol Go'),
       ...tgoOrders(state).where((o) => o['testPackage'] != true &&
          !const ['Cancelled', 'UnSupplied'].contains(o['status']))],
      from: businessDay, to: businessDay,
    );
    final attention = attentionItems(state, businessDay, clock);

    final hero = _Hero(
      revenue: today.revenueCents,
      orders: today.orders,
      average: today.averageCents,
      collected: collected,
      vsYesterday: percentChange(today.revenueCents, yesterday.revenueCents),
      vsLastWeek: percentChange(today.revenueCents, lastWeek.revenueCents),
      ordersVsYesterday: percentChange(today.orders, yesterday.orders),
      hourly: hourly,
      nowHour: minute ~/ 60,
      peak: peak,
      onNewOrder: onNewOrder,
    );
    final attentionCard = _Attention(items: attention, onNavigate: onNavigate);
    final liveTiles = _Grid(minTileWidth: 190, children: [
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
        icon: Icons.pending_actions_outlined,
        label: 'Ödenmemiş',
        value: formatTry(live.unpaidCents),
        detail: live.cancelledToday == 0
            ? 'Açık masa ve Gel-Al bakiyesi'
            : 'Bugün ${live.cancelledToday} iptal',
        onTap: () => onNavigate('tables'),
      ),
      _Live(
        icon: Icons.menu_book_outlined,
        label: 'Açık Hesaplar',
        value: formatTry(accounts.fold<int>(0, (sum, a) => sum + a.dueCents)),
        detail: '${accounts.length} müşteri · Gel-Al veresiye',
        onTap: () => onNavigate('open-accounts'),
      ),
    ]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onlineWarning != null) ...[
          _Notice(text: onlineWarning!),
          const SizedBox(height: 14),
        ],
        LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 1000) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [hero, const SizedBox(height: 14), attentionCard],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 7, child: hero),
                const SizedBox(width: 14),
                Expanded(flex: 4, child: attentionCard),
              ],
            ),
          );
        }),
        const SizedBox(height: 22),
        const _SectionLabel('Şu an'),
        const SizedBox(height: 10),
        liveTiles,
        const SizedBox(height: 22),
        LayoutBuilder(builder: (context, box) {
          final side = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ChannelMix(sales: today),
              const SizedBox(height: 14),
              _TopProducts(rows: top, peak: peak),
            ],
          );
          final chart = DashboardSales(
            state: state,
            businessDay: businessDay,
            showSummary: false,
          );
          if (box.maxWidth < 1100) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [chart, const SizedBox(height: 14), side],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: chart),
              const SizedBox(width: 14),
              Expanded(flex: 2, child: side),
            ],
          );
        }),
        const SizedBox(height: 14),
        _Reconciliation(r: dayReconciliation(state, businessDay)),
      ],
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.children, required this.minTileWidth});
  final List<Widget> children;
  final double minTileWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = children.length;
      final fit = ((box.maxWidth + 14) / (minTileWidth + 14)).floor().clamp(1, n);
      final rows = (n / fit).ceil();
      final columns = (n / rows).ceil();
      final width = (box.maxWidth - 14 * (columns - 1)) / columns;
      return Wrap(
        spacing: 14,
        runSpacing: 14,
        children: [for (final c in children) SizedBox(width: width, child: c)],
      );
    },
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Row(children: [
    Container(width: 4, height: 14, decoration: BoxDecoration(
      color: NohutBrand.gold, borderRadius: BorderRadius.circular(2))),
    const SizedBox(width: 8),
    Text(text.toUpperCase(), style: const TextStyle(fontSize: 12,
      letterSpacing: 1.3, fontWeight: FontWeight.w800, color: NohutBrand.muted)),
  ]);
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: const Color(0xffFFF6E0),
      borderRadius: BorderRadius.circular(16),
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

/// Percentage pill, light on the dark hero.
class _Delta extends StatelessWidget {
  const _Delta(this.label, this.change);
  final String label;
  final double? change;

  @override
  Widget build(BuildContext context) {
    final value = change;
    final flat = value == null || value.abs() < 0.5;
    final up = (value ?? 0) > 0;
    final color = value == null || flat
        ? const Color(0xffD3E3D8)
        : up ? const Color(0xff9FE0B5) : const Color(0xffFFB4A8);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0x1FFFFFFF),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('$label ', style: const TextStyle(fontSize: 12, color: Color(0xffBFD6C8))),
        if (value == null)
          Text('—', style: TextStyle(fontSize: 12, color: color))
        else ...[
          Icon(flat ? Icons.remove : up ? Icons.arrow_upward : Icons.arrow_downward,
            size: 13, color: color),
          Text('%${value.abs().toStringAsFixed(0)}', style: TextStyle(
            fontSize: 12, fontWeight: FontWeight.w800, color: color)),
        ],
      ]),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.revenue,
    required this.orders,
    required this.average,
    required this.collected,
    required this.vsYesterday,
    required this.vsLastWeek,
    required this.ordersVsYesterday,
    required this.hourly,
    required this.nowHour,
    required this.peak,
    required this.onNewOrder,
  });
  final int revenue, orders, average, nowHour;
  final ({int cashCents, int cardCents, int refundCents}) collected;
  final double? vsYesterday, vsLastWeek, ordersVsYesterday;
  final List<int> hourly;
  final ({int hour, int orders})? peak;
  final VoidCallback? onNewOrder;

  @override
  Widget build(BuildContext context) {
    Widget stat(String label, String value, String sub) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Color(0xffA9C6B4),
          fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
          child: Text(value, style: const TextStyle(fontSize: 22,
            fontWeight: FontWeight.w800, color: Colors.white))),
        const SizedBox(height: 2),
        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: Color(0xff8FB19D))),
      ]),
    );
    final peakCount = hourly.fold<int>(0, (m, v) => v > m ? v : m);
    return Container(
      padding: const EdgeInsets.fromLTRB(26, 24, 26, 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0xff1D5A45), Color(0xff0F3427)]),
        boxShadow: const [BoxShadow(color: Color(0x33123B2D), blurRadius: 24, offset: Offset(0, 10))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Icon(Icons.payments_outlined, size: 18, color: NohutBrand.gold),
            const SizedBox(width: 8),
            const Expanded(child: Text('BUGÜNKÜ CİRO', style: TextStyle(
              fontSize: 12, letterSpacing: 1.4, fontWeight: FontWeight.w800,
              color: Color(0xffD9C48F)))),
            if (onNewOrder != null)
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: NohutBrand.gold,
                  foregroundColor: const Color(0xff1B2A22),
                  minimumSize: const Size(0, 42),
                  shape: const StadiumBorder(),
                ),
                onPressed: onNewOrder,
                icon: const Icon(Icons.add, size: 20),
                label: const Text('Sipariş Al'),
              ),
          ]),
          const SizedBox(height: 10),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
            child: Text(formatTry(revenue), style: const TextStyle(
              fontSize: 54, height: 1.05, fontWeight: FontWeight.w800, color: Colors.white))),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            Tooltip(message: 'Dün aynı saate kadar', child: _Delta('Dün', vsYesterday)),
            Tooltip(message: 'Geçen hafta aynı gün, aynı saate kadar',
              child: _Delta('Geçen hafta', vsLastWeek)),
          ]),
          const SizedBox(height: 20),
          SizedBox(
            height: 64,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var h = 0; h < 24; h++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      child: Tooltip(
                        message: '${h.toString().padLeft(2, '0')}:00 · ${hourly[h]} sipariş',
                        child: Container(
                          height: peakCount == 0 ? 3 : 3 + 61 * hourly[h] / peakCount,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: peak != null && peak!.hour == h
                                ? NohutBrand.gold
                                : h == nowHour
                                    ? const Color(0xffBFE3CC)
                                    : const Color(0x4DFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(children: [
            const Text('Saatlik sipariş', style: TextStyle(fontSize: 11.5, color: Color(0xff8FB19D))),
            const Spacer(),
            if (peak != null)
              Text('Yoğun saat ${peak!.hour.toString().padLeft(2, '0')}:00 · ${peak!.orders} sipariş',
                style: const TextStyle(fontSize: 11.5, color: Color(0xffD9C48F), fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 16),
          Container(height: 1, color: const Color(0x26FFFFFF)),
          const SizedBox(height: 16),
          Row(children: [
            stat('Sipariş', '$orders', ordersVsYesterday == null ? 'Dünle kıyas yok'
                : 'Dün %${ordersVsYesterday!.toStringAsFixed(0)}'),
            stat('Ortalama sepet', formatTry(average), 'Sipariş başına'),
            stat('Tahsil edilen', formatTry(collected.cashCents + collected.cardCents),
              'Nakit ${formatTry(collected.cashCents)} · Kart ${formatTry(collected.cardCents)}'),
          ]),
        ],
      ),
    );
  }
}

class _Attention extends StatelessWidget {
  const _Attention({required this.items, required this.onNavigate});
  final List<AttentionItem> items;
  final ValueChanged<String> onNavigate;

  @override
  Widget build(BuildContext context) {
    const colors = {
      'alert': Color(0xffC8372D),
      'warn': Color(0xffD08A14),
      'info': Color(0xff4D7C6D),
    };
    return _Panel(
      title: 'Dikkat Gerektirenler',
      trailing: items.isEmpty ? null : Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: const Color(0xffFBE9E6), borderRadius: BorderRadius.circular(20)),
        child: Text('${items.length}', style: const TextStyle(
          fontWeight: FontWeight.w800, color: Color(0xffC8372D))),
      ),
      child: items.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 22),
              child: Column(children: const [
                Icon(Icons.check_circle_outline, size: 44, color: Color(0xff2E7D4F)),
                SizedBox(height: 10),
                Text('Her şey yolunda', style: TextStyle(
                  fontWeight: FontWeight.w800, fontSize: 16)),
                SizedBox(height: 2),
                Text('Şu an müdahale gerektiren bir durum yok.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NohutBrand.muted, fontSize: 12.5)),
              ]),
            )
          : Column(children: [
              for (final it in items.take(5))
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onNavigate(it.target),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        margin: const EdgeInsets.only(top: 5),
                        width: 10, height: 10,
                        decoration: BoxDecoration(
                          color: colors[it.level], shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(it.title, style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 13.5)),
                          const SizedBox(height: 2),
                          Text(it.detail, style: const TextStyle(
                            color: NohutBrand.muted, fontSize: 12)),
                        ],
                      )),
                      const Icon(Icons.chevron_right, size: 18, color: Color(0xffA9B3AD)),
                    ]),
                  ),
                ),
              if (items.length > 5)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('+${items.length - 5} daha', style: const TextStyle(
                    color: NohutBrand.muted, fontSize: 12)),
                ),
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
    final accent = alert ? alertColor : NohutBrand.green;
    return Material(
      color: alert ? const Color(0xffEAF1F8) : Colors.white,
      borderRadius: BorderRadius.circular(22),
      elevation: 1.5,
      shadowColor: const Color(0x14123B2D),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Container(
                  width: 38, height: 38,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 20, color: accent),
                ),
                const Spacer(),
                const Icon(Icons.arrow_outward, size: 16, color: Color(0xffA9B3AD)),
              ]),
              const SizedBox(height: 14),
              Text(label, style: const TextStyle(fontSize: 12.5,
                color: NohutBrand.muted, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                child: Text(value, maxLines: 1,
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: accent))),
              const SizedBox(height: 4),
              Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: NohutBrand.muted)),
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
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(24),
      boxShadow: const [BoxShadow(color: Color(0x14123B2D), blurRadius: 14, offset: Offset(0, 4))],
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
        if ((sales.channelOrders[c] ?? 0) > 0) c,
    ];
    return _Panel(
      title: 'Kanal Dağılımı',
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
                      Text('${sales.channelOrders[c]} sipariş',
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
