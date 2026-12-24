// §24.3 Personel Ana Sayfa: the signed-in employee's own week (actual hours,
// plan, pay) from the server session, today's floor at a glance and the
// quick actions. Colleagues appear with plan and hours only (team_week.dart).
//
// Layout chosen by the owner (2026-11-27, option A "Özet kartı"): sans-serif,
// one-line greeting, the week card with the next shift first, then compact
// action tiles and the restaurant strip.
import 'dart:async';


import 'tr.dart';
import 'currency.dart';
import 'duty_card.dart';
import 'menu_qr_page.dart';
import 'heard_reviews.dart';
import 'kitchen_card.dart';
import 'recipes_page.dart' show RecipesPage;
import 'money_page.dart';
import 'my_work_stats.dart';
import 'performance_page.dart';
import 'pos_api.dart';
import 'desk.dart';
import 'style.dart';
import 'team_week.dart';
import 'week_look.dart' show ltrText, weekDeep, weekGold;
import 'work_page.dart' show WorkFormat;

class PersonelDashboard extends StatefulWidget {
  const PersonelDashboard({
    super.key,
    required this.api,
    required this.name,
    required this.busyTables,
    required this.liveOrders,
    required this.openOrders,
    required this.onTables,
    required this.onNewOrder,
    required this.onOrders,
    required this.onWork,
    required this.onLogin,
    this.online = true,
  });
  final NohutApi api;
  final bool online;
  final String? name;
  final int busyTables, openOrders;
  /// "Şu Anki Siparişler" (live_orders.dart).
  final Widget liveOrders;
  final VoidCallback onTables, onNewOrder, onOrders, onLogin;
  /// Opens Mesai ve Maaşım: 0 Mesai & Vardiya, 1 Maaş; [add] opens a form.
  final void Function([int tab, String? add]) onWork;

  @override
  State<PersonelDashboard> createState() => _PersonelDashboardState();
}

class _PersonelDashboardState extends State<PersonelDashboard> {
  Json? week, perf;
  String? today;
  String? error;
  bool loading = false;

  bool get _canWork => widget.api.signedIn && widget.api.sessionEmployeeId != null;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(appCurrency.load());
    _rates = Timer.periodic(const Duration(minutes: 15), (_) => unawaited(appCurrency.refresh()));
  }

  late final Timer _rates;

  @override
  void dispose() { _rates.cancel(); super.dispose(); }

  Future<void> _load() async {
    if (!_canWork) return;
    unawaited(appCurrency.refresh());
    setState(() { loading = true; error = null; });
    try {
      // Own performance for today; a failure only hides the numbers.
      unawaited(_loadPerformance());
      final (status, body) = await widget.api.work('GET', 'week');
      if (!mounted) return;
      if (status == 200 && body['week'] is Map) {
        setState(() { week = Map<String, dynamic>.from(body['week'] as Map); today = '${body['today'] ?? ''}'; });
      } else {
        setState(() => error = 'Haftalık bilgiler alınamadı.');
      }
    } catch (_) {
      if (mounted) setState(() => error = 'Haftalık bilgiler alınamadı. Bağlantınızı kontrol edin.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _loadPerformance() async {
    try {
      final (status, body) = await widget.api.work('GET', 'performance', query: {'range': 'day'});
      if (mounted && status == 200 && body['performance'] is Map) {
        setState(() => perf = Map<String, dynamic>.from(body['performance'] as Map));
      }
    } catch (_) {/* shown as a tap-through card without numbers */}
  }

  Widget _performanceCard(BuildContext context) {
    final nc = context.nohut;
    final d = perf;
    int i(Object? v) => v is num ? v.toInt() : 0;
    return Card(
      key: const ValueKey('home-performance'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => DeskMenu.open(context, 'performance', PerformancePage(api: widget.api)),
        child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12), child: Row(children: [
          Container(width: 36, height: 36,
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(10)),
            child: Icon(Icons.insights_outlined, size: 20,
              color: Theme.of(context).colorScheme.onSecondaryContainer)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Performansım · Bugün', style: TextStyle(fontFamily: 'Barlow', fontSize: 13,
              fontWeight: FontWeight.w700, color: nc.muted)),
            const SizedBox(height: 2),
            Text(d == null ? 'Ayrıntıları görmek için dokunun'
                : '${money(i(d['salesCents']))} · ${i(d['orders'])} sipariş',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontFamily: 'Barlow', fontSize: d == null ? 14 : 18,
                fontWeight: FontWeight.w700, color: nc.heading)),
          ])),
          Icon(Icons.chevron_right, color: nc.muted),
        ])),
      ),
    );
  }

  Json? get _nextPlan {
    final t = today ?? '';
    final plans = rows(week?['plans']).where((p) => p['dayOff'] != true && p['cancelled'] != true &&
        '${p['date']}'.compareTo(t) >= 0).toList()
      ..sort((a, b) => '${a['date']} ${a['start']}'.compareTo('${b['date']} ${b['start']}'));
    return plans.firstOrNull;
  }

  // ------------------------------------------------------------ shared bits
  Map get _status => week?['status'] is Map ? week!['status'] as Map : const {};
  Map? get _pay {
    final pay = week?['pay'] is Map ? week!['pay'] as Map : null;
    return pay != null && pay['payrollEligible'] != false ? pay : null;
  }
  String? get _name {
    final emp = week?['employee'] is Map ? week!['employee'] as Map : const {};
    return emp['name'] is String ? '${emp['name']}' : widget.name;
  }
  String _m(Object? v) => v is int ? appCurrency.text(v) : '—';
  String get _dateLabel => today == null ? 'Ana Sayfa' : WorkFormat.day(today!);
  String? get _nextLabel {
    final n = _nextPlan;
    return n == null ? null : '${WorkFormat.day('${n['date']}')} · ${n['start']}–${n['end']}';
  }

  TextStyle _label(BuildContext context) => TextStyle(fontFamily: 'Barlow', fontSize: 12.5,
      fontWeight: FontWeight.w700, letterSpacing: .4, color: context.nohut.muted);

  /// The week card's body when there is nothing to show yet.
  Widget? _weekPlaceholder(BuildContext context) {
    if (!_canWork) {
      return NohutEmpty(icon: Icons.badge_outlined,
          message: 'Mesai, vardiya ve maaşınızı görmek için kendi hesabınızla giriş yapın.',
          action: 'Giriş Yap', onAction: widget.onLogin);
    }
    if (loading && week == null) return const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator());
    if (error != null && week == null) {
      return NohutEmpty(icon: Icons.cloud_off_outlined, message: error!, action: 'Tekrar dene', onAction: _load);
    }
    return null;
  }

  List<(IconData, String, VoidCallback, String?)> get _service => [
    (Icons.table_restaurant_outlined, 'Masalar', widget.onTables, '${widget.busyTables}/5 dolu'),
    (Icons.add_shopping_cart, 'Sipariş Al', widget.onNewOrder, null),
    (Icons.receipt_long_outlined, 'Siparişler', widget.onOrders,
        widget.openOrders == 0 ? null : '${widget.openOrders} açık'),
    // Owner 2026-12-22: shown to a guest from the phone.
    (Icons.qr_code_2, 'QR Menü', () => openMenuQr(context), null),
    // Owner 2026-12-24: a quick action, not a card.
    if (widget.api.cloud case final link?) (Icons.soup_kitchen_outlined, 'Tarifler', () => DeskMenu.open(context, 'recipes', RecipesPage(link: link)), null),
  ];
  List<(IconData, String, VoidCallback, String?)> get _work => [
    (Icons.more_time, 'Mesai Ekle', () => widget.onWork(0, 'work'), null),
    (Icons.edit_calendar_outlined, 'Vardiya Ekle', () => widget.onWork(0, 'plan'), null),
    (Icons.payments_outlined, 'Maaş & Avans', () => widget.onWork(1), null),
  ];

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: LayoutBuilder(builder: (context, c) {
      // Tablets: a readable column, centred.
      final side = isDesk(context) ? ((c.maxWidth - 1240) / 2).clamp(24.0, 400.0) : c.maxWidth > 720 ? (c.maxWidth - 680) / 2 : 16.0;
      final children = _summary(context, c.maxWidth);
      return ListView(key: const ValueKey('home-summary'),
          padding: EdgeInsets.fromLTRB(side, 10, side, 24), children: children);
    }),
  );

  // ------------------------------------------------------- A: Özet kartı
  List<Widget> _summary(BuildContext context, double width) {
    final nc = context.nohut;
    final name = _name;
    return [
      Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name == null ? 'Hoş geldiniz' : 'Merhaba, $name', key: const ValueKey('home-greeting'),
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontFamily: 'Barlow', fontSize: 22, fontWeight: FontWeight.w700, color: nc.heading)),
          Text(_dateLabel, style: TextStyle(fontFamily: 'Barlow', fontSize: 14, color: nc.muted)),
        ])),
      ]),
      const SizedBox(height: 12),
      DeskSplit(left: [
      if (_canWork && widget.api.cloudMode) ...[
        const HearReviewsCard(),
        DutyCard(api: widget.api, onChanged: _load),
        const SizedBox(height: 12),
        widget.liveOrders,
        const SizedBox(height: 12),
        // Owner 2026-12-23: Personel see each other.
        TeamScope(link: widget.api.cloud!, builder: (context, weeks) => TeamDayCard(weeks: weeks,
            onOpen: () => DeskMenu.open(context, 'team', TeamPage(link: widget.api.cloud!)))),
        const SizedBox(height: 12),
        KitchenCard(link: widget.api.cloud!),
        MoneyCard(link: widget.api.cloud!),
        const SizedBox(height: 12),
      ] else ...[widget.liveOrders, const SizedBox(height: 12)],
      _weekCard(context),
      ], right: [
      if (!isDesk(context)) const SizedBox(height: 16),
      Text('HIZLI İŞLEMLER', style: _label(context)),
      const SizedBox(height: 8),
      _tiles(context, width, [..._service, if (_canWork) ..._work]),
      if (_canWork && week != null && today != null && today!.isNotEmpty) ...[
        const SizedBox(height: 12),
        MyWorkStatsCard(api: widget.api, today: today!, currentWeek: week, onOpen: () => widget.onWork(1)),
      ],
      if (_canWork) ...[const SizedBox(height: 12), _performanceCard(context)],
      ]),
    ];
  }

  Widget _weekCard(BuildContext context) => ListenableBuilder(listenable: appCurrency, builder: (context, _) => _weekBody(context));

  Widget _weekBody(BuildContext context) {
    final placeholder = _weekPlaceholder(context);
    if (placeholder != null) return Card(child: placeholder);
    const on = Colors.white;
    final soft = Colors.white.withValues(alpha: .72);
    final pay = _pay;
    final next = _nextLabel;
    final expected = week == null || pay == null ? null : expectedPay(week!, today ?? '');
    Widget stat(String label, String value, {String? note, Key? key}) => Expanded(key: key, child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontFamily: 'Barlow', fontSize: 13, color: soft, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(value,
            style: const TextStyle(fontFamily: 'Barlow', fontSize: 22, color: on, fontWeight: FontWeight.w700))),
        if (note != null) Text(note, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontFamily: 'Barlow', fontSize: 12.5, color: soft)),
      ]));
    return Material(
      key: const ValueKey('home-week'),
      color: context.nohut.brandPanel,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 12), child: Column(children: [
          Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Bu hafta', style: TextStyle(fontFamily: 'Barlow', fontSize: 16, fontWeight: FontWeight.w700, color: on)),
              if (_status['status'] is String) Text('${_status['status']}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Barlow', fontSize: 13, color: soft)),
            ])),
            if (pay != null) _currency(),
          ]),
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, c) {
            final hours = [stat('Çalışılan', WorkFormat.hours(_status['minutes'])),
              stat('Plan', WorkFormat.hours(week?['plannedMinutes']))];
            // Each sum under its hours: earned under worked, expected under planned.
            final sums = pay == null ? <Widget>[] : [stat('Kazanılan', _m(pay['earnedCents'])),
              if (expected != null) stat('Tahmini maaş', _m(expected.cents), key: const ValueKey('home-expected-pay'),
                  note: expected.minutes > 0 ? '+ ${WorkFormat.hours(expected.minutes)} plan' : null)
              else stat('Kalan', _m(pay['remainingCents']))];
            final paid = pay == null || expected == null ? <Widget>[]
                : [stat('Alınan', _m(pay['paidCents'])), stat('Kalan', _m(pay['remainingCents']))];
            Widget line(List<Widget> l) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: l);
            // Two money values side by side only when they fit at full size.
            if (c.maxWidth >= 520) return Column(children: [line([...hours, ...sums]), if (paid.isNotEmpty) ...[const SizedBox(height: 10), line(paid)]]);
            return Column(children: [for (final (i, l) in [hours, sums, paid].indexed) if (l.isNotEmpty) ...[if (i > 0) const SizedBox(height: 10), line(l)]]);
          }),
          if (pay != null && appCurrency.picked != 'TRY') Padding(padding: const EdgeInsets.only(top: 10), child: Align(alignment: AlignmentDirectional.centerStart,
            child: Text(switch (appCurrency.rates[appCurrency.shown]) {
              final r? => '${ltrText('1 ${appCurrency.shown == 'EUR' ? '€' : appCurrency.shown} = ${money((r.lira * 100).round())}')}${r.date.isEmpty ? '' : ' · ${WorkFormat.day(r.date)}'} · yaklaşık',
              _ => appCurrency.failed ? 'Kur alınamadı.' : 'Kur alınıyor…',
            }, key: const ValueKey('home-rate'), style: TextStyle(fontFamily: 'Barlow', fontSize: 12.5, color: soft)))),
        ])),
        InkWell(
          key: const ValueKey('home-next-shift'),
          onTap: () => widget.onWork(),
          child: Container(
            color: Colors.black.withValues(alpha: .18),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(children: [
              Icon(Icons.event_outlined, size: 19, color: soft),
              const SizedBox(width: 10),
              // Two lines so the shift's date and times never clip (QA-22).
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Sıradaki vardiya', style: TextStyle(fontFamily: 'Barlow', fontSize: 12.5, color: soft,
                    fontWeight: FontWeight.w600)),
                Text(next ?? 'Planlı vardiya yok', softWrap: true,
                    style: const TextStyle(fontFamily: 'Barlow', fontSize: 15, fontWeight: FontWeight.w700, color: on)),
              ])),
              Icon(Icons.chevron_right, color: soft),
            ]),
          ),
        ),
      ]),
    );
  }

  /// ₺ / € / MAD for the sums of the card.
  Widget _currency() => Container(padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .22), borderRadius: BorderRadius.circular(11)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [for (final c in CurrencyChoice.codes) Material(
      color: c == appCurrency.picked ? weekGold : Colors.transparent, borderRadius: BorderRadius.circular(8), clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey('home-currency-$c'), onTap: () => appCurrency.pick(c), child: Semantics(selected: c == appCurrency.picked, button: true,
        child: Container(constraints: const BoxConstraints(minWidth: 38, minHeight: 34), alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Text(switch (c) { 'TRY' => '₺', 'EUR' => '€', _ => c }, style: TextStyle(fontFamily: 'Barlow', fontSize: 14, fontWeight: FontWeight.w800,
              color: c == appCurrency.picked ? weekDeep : Colors.white))))))]));

  Widget _tiles(BuildContext context, double width, List<(IconData, String, VoidCallback, String?)> items) {
    final nc = context.nohut;
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 560 ? 3 : 2;
      Widget tile((IconData, String, VoidCallback, String?) item) {
        final (icon, label, onTap, _) = item;
        return Material(
          color: nc.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: nc.outline)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(onTap: onTap, child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: Row(children: [
              Container(width: 32, height: 32, decoration: BoxDecoration(color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(9)),
                child: Icon(icon, size: 19, color: scheme.onSecondaryContainer)),
              const SizedBox(width: 10),
              Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Barlow', fontSize: 15, fontWeight: FontWeight.w700, color: nc.ink, height: 1.15))),
            ])),
          )),
        );
      }
      // Rows of equal height: a wrapped label grows its whole row (QA-22).
      return Column(children: [
        for (var i = 0; i < items.length; i += cols) ...[
          if (i > 0) const SizedBox(height: 8),
          IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var j = i; j < i + cols; j++) ...[
              if (j > i) const SizedBox(width: 8),
              Expanded(child: j < items.length ? tile(items[j]) : const SizedBox()),
            ],
          ])),
        ],
      ]);
    });
  }
}
