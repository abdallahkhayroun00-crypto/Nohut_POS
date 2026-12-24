
import 'tr.dart';
import 'pos_api.dart' show Json, money;
import 'style.dart';

/// Yönetici Genel Bakış, laid out like the Windows POS Genel Bakış
/// (owner 2026-12-19: "same as pos"): BUGÜN TOPLAM + channel tiles,
/// KPI cards with Dün / Geçen hafta deltas, "Şu An" live tiles and the
/// channel mix. Built only from the cloud day projection; platform
/// commissions are unknown here, so amounts are gross and say so.
class CloudOverview extends StatelessWidget {
  const CloudOverview({
    super.key,
    required this.today,
    this.yesterday,
    this.lastWeek,
    this.now,
    this.isToday = true,
    required this.onNavigate,
    this.platformPanel,
    this.kitchen,
    this.hourly,
    this.recent = const [],
    this.loadDay,
    this.day,
  });

  /// Loads another day's cloud projection, for the channel mix's Bu Hafta /
  /// Bu Ay totals (imported Yemeksepeti / Migros days live on past days).
  final Future<Json?> Function(String day)? loadDay;
  /// The selected business day (yyyy-mm-dd); defaults to Istanbul today.
  final String? day;

  final Json? today, yesterday, lastWeek;
  final DateTime? now;
  final bool isToday;
  final ValueChanged<String> onNavigate;
  /// Falafel | Dürüm of today, with its own space below.
  final Widget? kitchen;
  final Widget? platformPanel, hourly;
  final List<Widget> recent;

  static const channels = ['Masa', 'Gel-Al', 'Trendyol Go', 'Yemeksepeti', 'Migros Yemek'];
  static const online = ['Trendyol Go', 'Yemeksepeti', 'Migros Yemek'];
  static const channelColors = <String, Color>{
    'Masa': Color(0xff184C3A),
    'Gel-Al': Color(0xff4D7C6D),
    'Trendyol Go': Color(0xffF27A1A),
    'Yemeksepeti': Color(0xffE91E63),
    'Migros Yemek': Color(0xffEF642B),
  };

  @override
  Widget build(BuildContext context) {
    final clock = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 3));
    final until = isToday ? clock.hour * 60 + clock.minute : null;
    final t = DaySummary.of(today);
    final y = yesterday == null ? null : DaySummary.of(yesterday, untilMinute: until);
    final w = lastWeek == null ? null : DaySummary.of(lastWeek, untilMinute: until);
    double? vs(int? a, int? b) => a == null || b == null || b == 0 ? null : (a - b) * 100 / b;
    final nc = context.nohut;
    final dayWord = isToday ? 'BUGÜN' : 'GÜN';

    final totalTile = _TotalTile(
      label: '$dayWord TOPLAM',
      total: t.total,
      net: t.net,
      orders: t.orders,
      change: vs(t.total, y?.total),
      parts: [
        (const Color(0xffA8D5BA), t.cents['Masa'] ?? 0),
        (const Color(0xff5E9C86), t.cents['Gel-Al'] ?? 0),
        (NohutStyle.gold, t.online),
      ],
    );
    final perPlatform = [
      for (final c in online)
        if ((t.cents[c] ?? 0) > 0) '${c.split(' ').first} ${money(t.cents[c]!)}',
    ];
    final tiles = [
      _ChannelTile(
        keyName: 'Masa',
        color: channelColors['Masa']!,
        icon: Icons.table_restaurant_outlined,
        title: 'Masa',
        caption: 'ödenen · rezervasyon dahil',
        cents: t.cents['Masa'] ?? 0,
        share: t.total == 0 ? 0 : (t.cents['Masa'] ?? 0) / t.total,
        detail: '${t.count['Masa'] ?? 0} adisyon',
        change: vs(t.cents['Masa'], y?.cents['Masa']),
        week: vs(t.cents['Masa'], w?.cents['Masa']),
      ),
      _ChannelTile(
        keyName: 'Gel-Al',
        color: channelColors['Gel-Al']!,
        icon: Icons.shopping_bag_outlined,
        title: 'Gel-Al',
        caption: 'tahsil edilen',
        cents: t.cents['Gel-Al'] ?? 0,
        share: t.total == 0 ? 0 : (t.cents['Gel-Al'] ?? 0) / t.total,
        detail: '${t.count['Gel-Al'] ?? 0} sipariş',
        change: vs(t.cents['Gel-Al'], y?.cents['Gel-Al']),
        week: vs(t.cents['Gel-Al'], w?.cents['Gel-Al']),
      ),
      _ChannelTile(
        keyName: 'Online',
        color: NohutStyle.gold,
        icon: Icons.delivery_dining_outlined,
        title: 'Online Siparişler',
        caption: 'platform brüt',
        cents: t.online,
        share: t.total == 0 ? 0 : t.online / t.total,
        detail: perPlatform.isEmpty ? '${t.onlineOrders} sipariş' : perPlatform.join(' · '),
        change: vs(t.online, y?.online),
        week: vs(t.online, w?.online),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth >= 980) {
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 13, child: totalTile),
                    const SizedBox(width: 12),
                    Expanded(flex: 31, child: _ChannelsCard(tiles: tiles)),
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                totalTile,
                const SizedBox(height: 12),
                if (box.maxWidth >= 600) _ChannelsCard(tiles: tiles) else _ChannelList(tiles: tiles),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) {
            final kpis = <Widget>[
              _Kpi(
                icon: Icons.receipt_long_outlined,
                label: 'Sipariş¦sayı',
                value: '${t.orders}',
                yesterday: vs(t.orders, y?.orders),
                lastWeek: vs(t.orders, w?.orders),
              ),
              _Kpi(
                icon: Icons.shopping_basket_outlined,
                label: 'Ortalama Sepet · Brüt',
                value: t.average == null ? '—' : money(t.average!),
                yesterday: vs(t.average, y?.average),
                lastWeek: vs(t.average, w?.average),
              ),
            ];
            // Owner 2026-12-22: one card split in Kart | Nakit.
            final paid = _CardCash(card: t.card, cash: t.cash, onTap: () => onNavigate('payments'));
            final made = [if (kitchen != null) ...[kitchen!, const SizedBox(height: 12)]];
            if (box.maxWidth >= 600) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...made, _Grid(minTileWidth: 210, children: [paid, ...kpis])]);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...made,
              paid, const SizedBox(height: 12), _Grid(minTileWidth: 150, children: kpis)]);
          },
        ),
        const SizedBox(height: 12),
        // Owner 2026-12-21: same three cards as the Windows POS.
        _Grid(
          minTileWidth: 250,
          children: [
            _Live(
              key: const ValueKey('overview-open-accounts'),
              icon: Icons.account_balance_wallet_outlined,
              label: 'Açık Hesaplar',
              value: t.openAccountCents == null ? '—' : money(t.openAccountCents!),
              detail: t.openAccountCents == null
                  ? 'Bulut özeti bekleniyor'
                  : t.openAccountOrders == 0 ? 'Açık hesap yok' : '${t.openAccountOrders} Gel-Al sipariş · veresiye',
              onTap: () => onNavigate('open-accounts'),
            ),
            _Live(
              key: const ValueKey('overview-unpaid'),
              icon: Icons.pending_actions_outlined,
              label: isToday ? 'Bugün Ödenmemiş' : 'Ödenmemiş',
              value: money(t.dayUnpaid),
              detail: t.dayUnpaidOrders == 0
                  ? 'Siparişlerin hepsi ödendi'
                  : '${t.dayUnpaidOrders} sipariş · ödenince ciroya girer',
              onTap: () => onNavigate('open-accounts'),
            ),
            _Live(
              key: const ValueKey('overview-month'),
              icon: Icons.calendar_month_outlined,
              label: 'Bu Ay',
              value: t.monthCents == null ? '—' : 'Brüt ${money(t.monthCents!)}',
              second: t.monthCents == null ? null : 'Net ${t.monthNetCents == null ? '—' : money(t.monthNetCents!)}',
              detail: t.monthCents == null
                  ? 'Bulut özeti bekleniyor'
                  : '${t.monthOrders} sipariş · ayın 1\'inden ${isToday ? 'bugüne' : 'bu güne'}',
              onTap: () => onNavigate('all-orders'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _SectionLabel(isToday ? 'Şu An' : 'Gün Sonu Durumu'),
        const SizedBox(height: 8),
        _Grid(
          minTileWidth: 240,
          children: [
            _Live(
              key: const ValueKey('overview-live-tables'),
              icon: Icons.table_restaurant_outlined,
              label: 'Açık Masa',
              value: '${t.openTables} / 5',
              detail: t.openTables == 0 ? 'Tüm masalar boş' : '${money(t.openTableCents)} hesap',
              onTap: () => onNavigate('tables'),
            ),
            _Live(
              icon: Icons.shopping_bag_outlined,
              label: 'Bekleyen Gel-Al',
              value: '${t.openPickups}',
              detail: 'Kapanmamış paket siparişler',
              onTap: () => onNavigate('tables'),
            ),
            _Live(
              icon: Icons.delivery_dining_outlined,
              label: 'Online Aktif',
              value: '${t.onlineActive}',
              detail: 'Bugün ${t.onlineOrders} online sipariş',
              alert: t.onlineActive > 0,
              onTap: () => onNavigate('online'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (t.service != null) ...[
          const _SectionLabel('Servis Süreleri'),
          const SizedBox(height: 8),
          _Service(t.service!, isToday: isToday),
          const SizedBox(height: 18),
        ],
        if (platformPanel != null) ...[platformPanel!, const SizedBox(height: 16)],
        const _SectionLabel('Satış Analizi'),
        const SizedBox(height: 8),
        _Grid(
          minTileWidth: 320,
          children: [
            _Panel(
              title: 'Kanal Dağılımı',
              child: _ChannelMix(summary: t, loadDay: loadDay,
                day: day ?? (now ?? DateTime.now()).toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10)),
            ),
            if (hourly != null)
              _Panel(
                title: 'Saatlik Yoğunluk',
                trailing: TextButton(
                  key: const ValueKey('home-demand'),
                  onPressed: () => onNavigate('demand'),
                  child: const Text('Haftalık'),
                ),
                child: hourly!,
              ),
          ],
        ),
        if (recent.isNotEmpty) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              const Expanded(child: _SectionLabel('Son Siparişler')),
              TextButton(onPressed: () => onNavigate('tables'), child: const Text('Tümü')),
            ],
          ),
          ...recent,
        ],
        const SizedBox(height: 8),
        Text(
          'Masa ve Gel-Al yalnız ödenen tutarla, online siparişler teslim edildiğinde sayılır. '
          'Net, platform kesintisi düşüldükten sonraki tahmindir. '
          'Dün ve geçen hafta karşılaştırması aynı saate kadardır.',
          style: TextStyle(fontSize: 12, color: nc.muted),
        ),
        const SizedBox(height: 18),
      ],
    );
  }
}

/// One business day from the cloud projection, optionally cut at a minute
/// of the day (Istanbul) so yesterday compares to "the same hour".
class DaySummary {
  DaySummary._();
  final cents = <String, int>{};
  final count = <String, int>{};
  int total = 0, orders = 0, online = 0, onlineOrders = 0, onlineActive = 0;
  int openTables = 0, openTableCents = 0, openPickups = 0, unpaid = 0, openAccounts = 0;
  /// Order amounts as booked (paid or not), for the basket average.
  int booked = 0;
  /// Still owed on this day's Masa / Gel-Al orders.
  int dayUnpaid = 0, dayUnpaidOrders = 0;
  int? cash, card;
  /// From nohut_owner_overview_totals; null when not available.
  int? monthCents, monthOrders, openAccountCents, openAccountOrders;
  /// Owner 2026-12-22: platform cut as a fraction, by channel name.
  final cuts = <String, double>{};
  int? monthNetCents;
  Json? service;
  /// Brüt minus the platforms' cut; null while a selling platform's cut is unknown.
  int? get net {
    var n = total;
    for (final c in CloudOverview.online) {
      final sold = cents[c] ?? 0;
      if (sold == 0) continue;
      if (cuts[c] == null) return null;
      n -= (sold * cuts[c]!).round();
    }
    return n;
  }
  int? get average => orders == 0 ? null : booked ~/ orders;
  static const _finished = {'Delivered', 'Cancelled', 'UnSupplied', 'closed'};

  static List<Json> _rows(Object? v) => v is List ? v.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList() : [];
  static int _i(Object? v) => v is int
      ? v
      : v is num
      ? v.toInt()
      : int.tryParse('$v') ?? 0;

  factory DaySummary.of(Json? d, {int? untilMinute}) {
    final s = DaySummary._();
    if (d == null) return s;
    for (final o in _rows(d['orders'])) {
      if (o['cancelled'] == true) continue;
      if (untilMinute != null) {
        final at = DateTime.tryParse('${o['createdAt']}');
        if (at != null) {
          final l = at.toUtc().add(const Duration(hours: 3));
          if (l.hour * 60 + l.minute > untilMinute) continue;
        }
      }
      final src = '${o['source']}';
      final total = _i(o['totalCents']);
      final isOnline = CloudOverview.online.contains(src);
      if (isOnline) {
        // Owner 2026-12-21: platform orders count once delivered.
        if (o['closed'] != true && !_finished.contains('${o['status']}')) s.onlineActive++;
        if (o['status'] != 'Delivered') continue;
      }
      // Masa / Gel-Al count only what was paid.
      final v = isOnline ? total : o['paidCents'] is num ? _i(o['paidCents']) : (o['closed'] == true ? total : 0);
      s.cents[src] = (s.cents[src] ?? 0) + v;
      s.count[src] = (s.count[src] ?? 0) + 1;
      s.total += v;
      s.booked += total;
      s.orders++;
      if (isOnline) {
        s.online += v;
        s.onlineOrders++;
      } else {
        final due = o['dueCents'] is num ? _i(o['dueCents']) : total - v;
        if (due > 0) {
          s.dayUnpaid += due;
          s.dayUnpaidOrders++;
        }
      }
    }
    final open = _rows(d['openAccounts']);
    s.openAccounts = open.length;
    for (final o in open) {
      final due = o['dueCents'] is num ? _i(o['dueCents']) : _i(o['totalCents']) - _i(o['paidCents']);
      s.unpaid += due < 0 ? 0 : due;
      if (o['source'] == 'Masa') {
        s.openTables++;
        s.openTableCents += _i(o['totalCents']);
      } else {
        s.openPickups++;
      }
    }
    if (d['cashCents'] is num) s.cash = _i(d['cashCents']);
    if (d['cardCents'] is num) s.card = _i(d['cardCents']);
    final totals = d['totals'];
    if (totals is Map) {
      int? n(Object? v) => v is num ? v.toInt() : null;
      s.monthCents = n(totals['monthCents']);
      s.monthNetCents = n(totals['monthNetCents']);
      if (totals['cuts'] is Map) {
        for (final e in (totals['cuts'] as Map).entries) {
          if (e.value is num) s.cuts['${e.key}'] = (e.value as num).toDouble();
        }
      }
      if (totals['service'] is Map) s.service = Map<String, dynamic>.from(totals['service'] as Map);
      s.monthOrders = n(totals['monthOrders']);
      s.openAccountCents = n(totals['openAccountCents']);
      s.openAccountOrders = n(totals['openAccountOrders']);
    }
    return s;
  }
}

Color _border(BuildContext c) => c.nohut.outline;

class _Grid extends StatelessWidget {
  const _Grid({required this.minTileWidth, required this.children});
  final double minTileWidth;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final cols = (box.maxWidth / minTileWidth).floor().clamp(1, children.length);
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += cols) {
        final part = children.sublist(i, (i + cols).clamp(0, children.length));
        rows.add(
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < cols; j++) ...[
                  if (j > 0) const SizedBox(width: 12),
                  Expanded(child: j < part.length ? part[j] : const SizedBox()),
                ],
              ],
            ),
          ),
        );
        if (i + cols < children.length) rows.add(const SizedBox(height: 12));
      }
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
    },
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    upperTr(text),
    style: TextStyle(fontSize: 12, letterSpacing: 1.3, fontWeight: FontWeight.w800, color: context.nohut.muted),
  );
}

/// Yesterday, and the same weekday of last week, both until this hour.
class DayDeltas extends StatelessWidget {
  const DayDeltas(this.day, this.week, {super.key, this.before = 'Dün'});
  /// What [day] is compared with.
  final String before;
  final double? day, week;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 10, runSpacing: 2, children: [_Delta(before, day), _Delta('Geçen hafta', week)]);
}

class _Delta extends StatelessWidget {
  const _Delta(this.label, this.change, {this.onDark = false});
  final String label;
  final double? change;
  final bool onDark;
  @override
  Widget build(BuildContext context) {
    final muted = onDark ? const Color(0xffBFD6C8) : context.nohut.muted;
    final v = change;
    if (v == null) return Text('$label —', style: TextStyle(fontSize: 12, color: muted));
    final flat = v.abs() < 0.5;
    final color = flat
        ? muted
        : v > 0
        ? (onDark ? const Color(0xff9FE0B5) : const Color(0xff1E7A46))
        : (onDark ? const Color(0xffFFB4A8) : const Color(0xffB3261E));
    return FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: TextStyle(fontSize: 12, color: muted)),
        Icon(
          flat
              ? Icons.remove
              : v > 0
              ? Icons.arrow_upward
              : Icons.arrow_downward,
          size: 13,
          color: color,
        ),
        Text(
          '%${v.abs().toStringAsFixed(0)}',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color),
        ),
      ],
    ));
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({required this.icon, required this.label, required this.value, this.yesterday, this.lastWeek});
  final IconData icon;
  final String label, value;
  final double? yesterday, lastWeek;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final fg = nc.ink;
    final muted = nc.muted;
    return Container(
      constraints: const BoxConstraints(minHeight: 128),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: nc.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: nc.heading),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              value,
              key: ValueKey('overview-kpi-$label'),
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: fg),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            children: [
              _Delta('Dün', yesterday),
              _Delta('Geçen hafta', lastWeek),
            ],
          ),
        ],
      ),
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
  /// A second amount under the first (Brüt / Net).
  final String? second;
  final IconData icon;
  final String label, value, detail;
  final VoidCallback onTap;
  final bool alert;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    const alertColor = Color(0xff325577);
    final accent = alert ? alertColor : nc.heading;
    return Material(
      color: alert ? const Color(0xffEAF1F8) : nc.card,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: alert ? alertColor.withValues(alpha: .5) : _border(context)),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: accent.withValues(alpha: .1), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 21, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(fontSize: 12, color: alert ? alertColor : nc.muted, fontWeight: FontWeight.w600),
                    ),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: alert ? alertColor : nc.ink),
                    ),
                    if (second != null)
                      Text(second!, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: nc.heading)),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: alert ? alertColor : nc.muted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: nc.muted),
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
      color: context.nohut.card,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _border(context)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
            ?trailing,
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

enum MixPeriod { day, week, month }

/// Days from the period start up to and including [day] (yyyy-mm-dd).
List<String> mixDays(String day, MixPeriod period) {
  final d = DateTime.parse(day);
  final end = DateTime.utc(d.year, d.month, d.day);
  final first = switch (period) {
    MixPeriod.day => end,
    MixPeriod.week => DateTime.utc(d.year, d.month, d.day - d.weekday + 1),
    MixPeriod.month => DateTime.utc(d.year, d.month, 1),
  };
  return [
    for (var x = first; !x.isAfter(end); x = DateTime.utc(x.year, x.month, x.day + 1))
      x.toIso8601String().substring(0, 10),
  ];
}

class _ChannelMix extends StatefulWidget {
  const _ChannelMix({required this.summary, required this.day, this.loadDay});
  final DaySummary summary;
  final String day;
  final Future<Json?> Function(String day)? loadDay;
  @override
  State<_ChannelMix> createState() => _ChannelMixState();
}

class _ChannelMixState extends State<_ChannelMix> {
  MixPeriod period = MixPeriod.day;
  ({Map<String, int> cents, Map<String, int> count, int total})? sum;
  bool loading = false;
  int _gen = 0;

  Future<void> _pick(MixPeriod p) async {
    setState(() { period = p; sum = null; });
    if (p == MixPeriod.day || widget.loadDay == null) return;
    final gen = ++_gen;
    setState(() => loading = true);
    try {
      final days = mixDays(widget.day, p);
      final rows = await Future.wait([
        for (final d in days) d == widget.day ? Future<Json?>.value(null) : widget.loadDay!(d)
            .then<Json?>((v) => v, onError: (_) => null),
      ]);
      final cents = <String, int>{}, count = <String, int>{};
      var total = 0;
      for (final (i, r) in rows.indexed) {
        final s = days[i] == widget.day ? widget.summary : DaySummary.of(r);
        for (final c in CloudOverview.channels) {
          cents[c] = (cents[c] ?? 0) + (s.cents[c] ?? 0);
          count[c] = (count[c] ?? 0) + (s.count[c] ?? 0);
        }
        total += s.total;
      }
      if (mounted && gen == _gen) setState(() => sum = (cents: cents, count: count, total: total));
    } finally {
      if (mounted && gen == _gen) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final s = period == MixPeriod.day || sum == null
        ? (cents: widget.summary.cents, count: widget.summary.count, total: widget.summary.total)
        : sum!;
    const labels = {MixPeriod.day: 'Gün', MixPeriod.week: 'Bu Hafta', MixPeriod.month: 'Bu Ay'};
    final total = s.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.loadDay != null) Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Wrap(spacing: 6, children: [
            for (final p in MixPeriod.values)
              ChoiceChip(
                key: ValueKey('channel-mix-${p.name}'),
                label: Text(labels[p]!),
                selected: period == p,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: loading ? null : (_) => _pick(p),
              ),
          ]),
        ),
        if (loading && period != MixPeriod.day)
          const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
        else if (total == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(period == MixPeriod.day ? 'Bu gün için satış kaydı yok.' : '${labels[period]} satış kaydı yok.',
              style: TextStyle(color: nc.muted)),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(money(total), key: const ValueKey('channel-mix-total'),
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: nc.heading)),
          ),
          for (final c in CloudOverview.channels)
            Padding(
              key: ValueKey('channel-mix-row-$c'),
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(color: CloudOverview.channelColors[c], shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(c, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      ),
                      Text('${s.count[c] ?? 0} sip. · ', style: TextStyle(color: nc.muted, fontSize: 12.5)),
                      Text(money(s.cents[c] ?? 0), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: LinearProgressIndicator(
                      minHeight: 7,
                      value: (s.cents[c] ?? 0) / total,
                      color: CloudOverview.channelColors[c],
                      backgroundColor: nc.outline.withValues(alpha: .5),
                    ),
                  ),
                ],
              ),
            ),
          if (period != MixPeriod.day)
            Text('Yemeksepeti / Migros: POS\'a aktarılan raporlardan.',
              style: TextStyle(fontSize: 11.5, color: nc.muted)),
        ],
      ],
    );
  }
}

class _TotalTile extends StatelessWidget {
  const _TotalTile({required this.label, required this.total, required this.net, required this.orders, required this.change, required this.parts});
  final String label;
  final int total, orders;
  final int? net;
  final double? change;
  final List<(Color, int)> parts;

  Widget _side(String label, String value, String key, Color color) => Expanded(child: Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 12.5, color: Color(0xffBFD6C8), fontWeight: FontWeight.w700)),
      FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart,
        child: Text(value, key: ValueKey(key), style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: color))),
    ]));

  @override
  Widget build(BuildContext context) {
    final sum = parts.fold<int>(0, (n, p) => n + p.$2);
    return Container(
      key: const ValueKey('overview-channel-Toplam'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(color: NohutStyle.green, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, letterSpacing: 1.4, fontWeight: FontWeight.w800, color: Color(0xffE2C47E)),
                ),
              ),
              if (change != null) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerEnd, child: _Delta('Dün', change, onDark: true)),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          // Owner 2026-12-22: one card, Brüt and Net side by side.
          Row(children: [
            _side('Brüt', money(total), 'overview-total', Colors.white),
            Container(width: 1, height: 46, margin: const EdgeInsets.symmetric(horizontal: 14), color: const Color(0x44FFFFFF)),
            _side('Net · tahmini', net == null ? '—' : money(net!), 'overview-net', const Color(0xffE2C47E)),
          ]),
          const SizedBox(height: 6),
          Text(
            '$orders sipariş · tüm kanallar',
            style: const TextStyle(fontSize: 13, color: Color(0xffBFD6C8), fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 10,
              child: Row(children: [
                if (sum == 0)
                  Expanded(child: Container(color: const Color(0x33FFFFFF)))
                else
                  for (final (c, v) in parts)
                    if (v > 0) Expanded(flex: (v * 1000 ~/ sum).clamp(1, 1000), child: Container(color: c)),
              ]),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            children: [
              for (final (c, l) in [(const Color(0xffA8D5BA), 'Masa'), (const Color(0xff5E9C86), 'Gel-Al'), (NohutStyle.gold, 'Online')])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 5),
                    Text(l, style: const TextStyle(fontSize: 11.5, color: Color(0xffBFD6C8))),
                  ],
                ),
            ],
          ),
        ],
      ),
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
    final nc = context.nohut;
    return Container(
      key: ValueKey('overview-channel-$keyName'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 18, color: color == NohutStyle.gold ? const Color(0xff9B6F24) : nc.heading),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: nc.ink),
                        ),
                      ),
                      Text(
                        '%${(share * 100).round()}',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: nc.muted),
                      ),
                    ],
                  ),
                  Text(caption, style: TextStyle(fontSize: 11.5, color: nc.muted)),
                  const SizedBox(height: 10),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      money(cents),
                      style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: nc.ink),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    detail,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: nc.muted),
                  ),
                  const SizedBox(height: 6),
                  DayDeltas(change, week),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Masa | Gel-Al | Online in one card (owner 2026-12-24).
class _ChannelsCard extends StatelessWidget {
  const _ChannelsCard({required this.tiles});
  final List<_ChannelTile> tiles;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: context.nohut.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: _border(context))),
    child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, t) in tiles.indexed) ...[if (i > 0) VerticalDivider(width: 1, color: _border(context)), Expanded(child: t)]])));
}

/// Phones: the three channel tiles as one compact card (one row each), so
/// the POS layout fits without three tall cards.
class _ChannelList extends StatelessWidget {
  const _ChannelList({required this.tiles});
  final List<_ChannelTile> tiles;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    return Container(
      decoration: BoxDecoration(
        color: nc.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, t) in tiles.indexed) ...[
            if (i > 0) Divider(height: 1, color: _border(context)),
            IntrinsicHeight(
              key: ValueKey('overview-channel-${t.keyName}'),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(width: 5, color: t.color),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 14, 12),
                      child: Row(
                        children: [
                          Icon(t.icon, size: 20, color: t.color == NohutStyle.gold ? const Color(0xff9B6F24) : nc.heading),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  t.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: nc.ink),
                                ),
                                Text(
                                  t.detail,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: nc.muted),
                                ),
                                const SizedBox(height: 2),
                                DayDeltas(t.change, t.week),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                money(t.cents),
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: nc.ink),
                              ),
                              Text(
                                '%${(t.share * 100).round()}',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: nc.muted),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Kart how much | Nakit how much, in one card (owner 2026-12-22).
class _CardCash extends StatelessWidget {
  const _CardCash({required this.card, required this.cash, required this.onTap});
  final int? card, cash;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    Widget side(IconData icon, String label, int? v, String key) => Expanded(child: Padding(
      padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(icon, size: 18, color: nc.heading), const SizedBox(width: 8),
          Expanded(child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: nc.muted)))]),
        const SizedBox(height: 8),
        FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(v == null ? '—' : money(v), key: ValueKey(key),
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: nc.ink))),
      ])));
    return Material(color: nc.card, borderRadius: BorderRadius.circular(16), child: InkWell(
      key: const ValueKey('overview-card-cash'), borderRadius: BorderRadius.circular(16), onTap: onTap,
      child: Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: _border(context))),
        child: IntrinsicHeight(child: Row(children: [
          side(Icons.credit_card, 'Kart', card, 'overview-card'),
          VerticalDivider(width: 1, color: _border(context)),
          side(Icons.payments_outlined, 'Nakit', cash, 'overview-cash'),
        ])))));
  }
}

String minutesText(Object? v) {
  if (v is! num) return '—';
  final m = v.round();
  return m < 60 ? '$m dk' : '${m ~/ 60} sa${m % 60 == 0 ? '' : ' ${m % 60} dk'}';
}

/// Teslim süresi, masada kalma and the busiest table (owner 2026-12-22).
class _Service extends StatelessWidget {
  const _Service(this.data, {required this.isToday});
  final Json data;
  final bool isToday;
  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    Map part(String k) => data[k] is Map ? data[k] as Map : const {};
    final d = part('today'), m = part('month');
    final word = isToday ? 'Bugün' : 'Gün';
    Widget card(String key, IconData icon, String label, String value, String detail) => Container(
      key: ValueKey(key), padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: _border(context))),
      child: Row(children: [
        Container(width: 40, height: 40, decoration: BoxDecoration(color: nc.heading.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(10)), child: Icon(icon, size: 21, color: nc.heading)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontSize: 12, color: nc.muted, fontWeight: FontWeight.w600)),
          Text(value, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: nc.ink)),
          Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: nc.muted)),
        ])),
      ]));
    Map? top(Map p) => p['tables'] is List && (p['tables'] as List).isNotEmpty ? (p['tables'] as List).first as Map : null;
    String name(Object? t) => '$t'.startsWith('Masa') ? '$t' : 'Masa $t';
    final dayTop = top(d), monthTop = top(m), best = dayTop ?? monthTop;
    return _Grid(minTileWidth: 240, children: [
      card('overview-delivery', Icons.timer_outlined, 'Ortalama Teslim', minutesText(d['deliveryMinutes']),
        (d['deliveryOrders'] ?? 0) == 0 && (m['deliveryOrders'] ?? 0) == 0
          ? '“Teslim Edildi” işaretlenince hesaplanır · Masa ve Gel-Al'
          : '$word ${d['deliveryOrders'] ?? 0} sipariş · bu ay ${minutesText(m['deliveryMinutes'])}'),
      card('overview-stay', Icons.chair_outlined, 'Masada Kalma', minutesText(d['stayMinutes']),
        '$word ${d['stayOrders'] ?? 0} masa · bu ay ${minutesText(m['stayMinutes'])}'),
      card('overview-top-table', Icons.table_restaurant_outlined, 'En Çok Sipariş Alan Masa',
        best == null ? '—' : name(best['table']),
        best == null ? 'Henüz masa siparişi yok' : [
          if (dayTop != null) '$word ${dayTop['orders']} sipariş · ${money((dayTop['cents'] as num? ?? 0).toInt())}',
          if (monthTop != null) 'bu ay ${name(monthTop['table'])}, ${monthTop['orders']} sipariş',
        ].join(' · ')),
    ]);
  }
}
