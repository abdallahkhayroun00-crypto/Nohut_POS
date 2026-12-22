import 'dart:io';
import 'package:flutter/material.dart';
import 'brand.dart';
import 'ledger_ui.dart';
import 'operations.dart';
import 'operations_ui.dart';
import 'pos_logic.dart';
import 'order_reporting.dart';
import 'report_activity.dart';
import 'platform_net.dart';

/// Where report CSV files are suggested: the user's Documents folder.
/// The program folder (Program Files) is not writable on Windows.
String reportExportFolder() {
  final env = Platform.environment;
  final home = env['USERPROFILE'] ?? env['HOME'];
  if (home == null || home.isEmpty) return Directory.systemTemp.path;
  final documents = Directory('$home${Platform.pathSeparator}Documents');
  return documents.existsSync() ? documents.path : home;
}

/// Date presets for the report filter, as Istanbul business days.
({String from, String to}) reportPreset(String preset, DateTime now) {
  final local = now.toUtc().add(const Duration(hours: 3));
  final today = DateTime.utc(local.year, local.month, local.day);
  String d(DateTime x) => x.toIso8601String().substring(0, 10);
  return switch (preset) {
    'Dün' => (from: d(today.subtract(const Duration(days: 1))),
        to: d(today.subtract(const Duration(days: 1)))),
    'Son 7 Gün' => (from: d(today.subtract(const Duration(days: 6))), to: d(today)),
    'Son 30 Gün' => (from: d(today.subtract(const Duration(days: 29))), to: d(today)),
    'Bu Ay' => (from: d(DateTime.utc(today.year, today.month, 1)), to: d(today)),
    'Tüm Tarihler' => (from: '', to: ''),
    _ => (from: d(today), to: d(today)),
  };
}

const reportPresets = ['Bugün', 'Dün', 'Son 7 Gün', 'Son 30 Gün', 'Bu Ay', 'Tüm Tarihler'];

class SalesReports extends StatefulWidget {
  const SalesReports({
    super.key, required this.state, required this.edit, this.onlineWarning, this.month,
  });
  final Json state;
  final EditState edit;
  final String? onlineWarning;
  /// `YYYY-MM`: opens on that month (Finans & Raporlar); null opens today.
  final String? month;
  @override
  State<SalesReports> createState() => _SalesReportsState();
}

class _SalesReportsState extends State<SalesReports> {
  static const tabs = [
    'Genel Bakış',
    'Yoğunluk',
    'Trendyol Analitik',
    'Satışlar',
    'Ürünler',
    'Hazırlık Süresi',
    'İptaller',
    'Mutabakat',
  ];
  String from = istanbulDay(DateTime.now()),
      to = istanbulDay(DateTime.now()),
      source = 'Tümü',
      tab = 'Genel Bakış';

  @override
  void initState() {
    super.initState();
    final m = widget.month;
    if (m == null) return;
    final first = DateTime.parse('$m-01');
    final last = DateTime(first.year, first.month + 1, 0).day;
    from = '$m-01';
    final end = '$m-$last';
    if (end.compareTo(to) < 0 || from.compareTo(to) > 0) to = end;
  }

  bool includes(String stamp) {
    final d = DateTime.tryParse(stamp);
    if (d == null) return false;
    final day = istanbulDay(d);
    return (from.isEmpty || day.compareTo(from) >= 0) &&
        (to.isEmpty || day.compareTo(to) <= 0);
  }

  Future<void> _editPlatformRate(String platform, {double? preset}) async {
    final current = preset ?? deliveryDeductionPercent(widget.state, platform);
    final schedule = feeSchedule(widget.state, platform);
    final answer = await askFields(context, '$platform · Kesinti Ayarı', [
      ('Toplam kesinti (%) · KDV dahil', current?.toString() ?? ''),
      ('Başlangıç tarihi (YYYY-MM-DD)', preset == null
          ? istanbulDay(DateTime.now()) : '2026-10-01'),
    ], validate: (values) {
      final p = double.tryParse(values.first.trim().replaceAll(',', '.'));
      if (p == null || !p.isFinite || p < 0 || p > 100) return '0–100 arasında yüzde girin';
      if (!validManualSalesDay(values[1].trim())) return 'Geçerli bir başlangıç tarihi girin';
      if (schedule.containsKey(values[1].trim())) return 'Bu tarihte zaten bir oran var';
      return null;
    });
    if (answer == null || !mounted) return;
    final percent = double.parse(answer.first.trim().replaceAll(',', '.'));
    final day = answer[1].trim();
    final later = schedule.keys.where((d) => d.compareTo(day) > 0).toList()..sort();
    final end = later.isEmpty ? 'sonraki oran değişikliğine' : later.first;
    if (await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('$platform · %$percent'),
      content: Text('$day dahil, $end kadar olan kayıtların tahmini kesintisi yeniden hesaplanır. Önceki günler korunur.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx,false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(ctx,true), child: const Text('Oranı ekle')),
      ],
    )) == true && mounted) {
      widget.edit((db) => addFee(db, platform, day, percent));
    }
  }

  Future<void> export(String name, String text) async {
    final v = await askFields(context, 'CSV Kaydet', [
      ('Dosya yolu', '${reportExportFolder()}${Platform.pathSeparator}$name-${from.isEmpty ? 'tum' : from}${to.isEmpty || to == from ? '' : '_$to'}.csv'),
    ]);
    if (v == null) return;
    try {
      final file = File(v[0]);
      if (file.existsSync()) throw const FormatException('Dosya zaten var');
      file.writeAsStringSync(text.startsWith('\uFEFF') ? text : '\uFEFF$text');
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('CSV kaydedildi')));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  static const _months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran',
    'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
  static String _humanDay(String day) {
    final d = DateTime.tryParse(day);
    return d == null ? day : '${d.day} ${_months[d.month - 1]} ${d.year}';
  }

  String get _periodTitle => from.isEmpty ? 'Tüm geçmiş'
      : from == to ? _humanDay(from) : '${_humanDay(from)} – ${_humanDay(to)}';

  Widget _choice(String label, bool selected, VoidCallback onTap, {Key? key}) =>
      InkWell(
        key: key,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 4),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(
            color: selected ? NohutBrand.green : Colors.transparent, width: 2))),
          child: Text(label, style: TextStyle(fontFamily: NohutBrand.bodyFont,
            fontSize: 14, color: selected ? NohutBrand.green : Ledger.muted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400)),
        ),
      );

  Widget _filterRow(String caption, List<Widget> children) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      SizedBox(width: 74, child: Text(caption, style: Ledger.caps)),
      Expanded(child: Wrap(spacing: 20, runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center, children: children)),
    ],
  );

  Widget _sheet(String title, {String? kicker, String? subtitle, Widget? action,
      required List<Widget> children}) => LedgerSheet(child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LedgerHead(kicker: kicker, title: title, subtitle: subtitle,
        trailing: action, size: 20),
      const SizedBox(height: 12),
      ...children,
    ],
  ));

  String _rateLabel(DeliveryNetEstimate p) => p.mixed
      ? (p.deductionCents == null ? 'Eksik oran'
          : p.manual ? 'Rapor/beyan dahil' : 'Birden fazla oran')
      : p.deductionPercent == null ? 'Bilinmiyor'
      : '%${p.deductionPercent!.toStringAsFixed(2).replaceAll('.', ',')}';

  Widget _rateHistory(String source) {
    final rates = feeSchedule(widget.state, source);
    final dates = rates.keys.toList()..sort((a, b) => b.compareTo(a));
    return Text(
      dates.isEmpty ? '$source · Henüz oran girilmedi'
        : '$source · Oran geçmişi · ${dates.length}: ' + [
            for (final d in dates)
              '${d.isEmpty ? 'Önceki dönem' : '$d itibarıyla'} '
              '%${rates[d].toString().replaceAll('.', ',')}',
          ].join(' · '),
      style: Ledger.small);
  }

  Widget _productRanking(List<MapEntry<String, (int, int)>> rows, {int? take}) {
    final top = rows.first.value.$2;
    final shown = take == null ? rows : rows.take(take).toList();
    return LedgerTable(
      columns: const [
        LedgerColumn('#', width: 34),
        LedgerColumn('Ürün', flex: 4),
        LedgerColumn('', flex: 3),
        LedgerColumn('Adet', flex: 1, end: true),
        LedgerColumn('Tutar', flex: 2, end: true),
      ],
      rows: [
        for (final (i, e) in shown.indexed) [
          Text('${i + 1}', style: Ledger.figure(13, color: Ledger.kicker)),
          ledgerCell(e.key, strong: i < 3),
          LedgerBar(top <= 0 ? 0 : e.value.$2 / top),
          ledgerCell('${e.value.$1}', figure: true),
          ledgerCell(formatTry(e.value.$2), figure: true),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = ledger(widget.state)
        .where(
          (e) =>
              includes(e.stamp) &&
              const ['Masa', 'Gel-Al'].contains(e.source) &&
              (source == 'Tümü' || e.source == source),
        )
        .toList();
    final sold = sales(widget.state)
        .where(
          (e) =>
              includes(e.stamp) &&
              const ['Masa', 'Gel-Al'].contains(e.source) &&
              (source == 'Tümü' || e.source == source),
        )
        .toList();
    final activity = ReportActivity(widget.state, includes, source);
    final platformNet = deliveryNetEstimates(widget.state, includes,
      source: source, withDailyDeclarations: true);
    final net = entries.fold<int>(0, (n, e) => n + e.amount),
        refund = entries
            .where((e) => e.amount < 0)
            .fold<int>(0, (n, e) => n - e.amount);
    final products = <String, (int, int)>{};
    for (final r in sold) {
      final old = products[r.product] ?? (0, 0);
      products[r.product] = (old.$1 + r.quantity, old.$2 + r.amount);
    }
    final finance =
        asMaps((widget.state['integrations'] as Map?)?['settlements'])
            .where(
              (r) =>
                  includes('${r['stamp']}') &&
                  (source == 'Tümü' || r['source'] == source),
            )
            .toList();
    final sorted = products.entries.toList()
      ..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    final onlineProducts = activity.onlineProducts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final trendyolOrders = asMaps(widget.state['trendyolGoOrders'])
        .where((order) => order['testPackage'] != true &&
            includes((order['createdAt'] ?? '').toString()) &&
            (source == 'Tümü' || source == 'Trendyol Go'))
        .toList();
    final hourly = <int, int>{};
    for (final order in trendyolOrders) {
      final created = DateTime.tryParse((order['createdAt'] ?? '').toString());
      if (created == null) continue;
      final hour = created.toUtc().add(const Duration(hours: 3)).hour;
      hourly[hour] = (hourly[hour] ?? 0) + 1;
    }
    final courierMilestones = <String, int>{};
    for (final stage in const ['nearby', 'picked_up', 'delivered']) {
      courierMilestones[stage] = trendyolOrders.where((o) =>
          asMaps(o['courierTimeline']).any((e) => e['stage'] == stage))
          .length;
    }
    final productCount = sold.fold<int>(0, (n, e) => n + e.quantity);
    final overview = <Widget>[
      if (platformNet.isNotEmpty)
        _sheet('Online Platformlar · Tahmini Net',
          kicker: 'Platform kesintisi',
          subtitle: 'Brüt - toplam platform kesintisi (KDV dahil) = '
            'tahmini kalan tutar. Banka ödemesi veya işletme kârı '
            'değildir; stopaj, iadeler ve kampanya farkları ayrıca '
            'mutabık kalınmalıdır.',
          children: [
            LedgerTable(
              columns: const [
                LedgerColumn('Platform', flex: 3),
                LedgerColumn('Teslim', flex: 1, end: true),
                LedgerColumn('Oran', flex: 2, end: true),
                LedgerColumn('Brüt', flex: 2, end: true),
                LedgerColumn('Kesinti', flex: 2, end: true),
                LedgerColumn('Tahmini Net', flex: 2, end: true),
                LedgerColumn('', width: 130, end: true),
              ],
              rows: [
                for (final p in platformNet) [
                  ledgerCell(p.source, strong: true),
                  ledgerCell('${p.orderCount}', figure: true),
                  ledgerCell(_rateLabel(p),
                    color: p.deductionCents == null ? Ledger.debit : Ledger.muted),
                  ledgerCell(formatTry(p.grossCents), figure: true),
                  ledgerCell(p.deductionCents == null ? '—'
                    : formatTry(p.deductionCents!), figure: true,
                    color: Ledger.muted),
                  ledgerCell(p.estimatedNetCents == null ? '—'
                    : formatTry(p.estimatedNetCents!), figure: true, strong: true),
                  TextButton(
                    key: ValueKey('platform-fee-edit-${p.source}'),
                    onPressed: () => _editPlatformRate(p.source),
                    child: const Text('Oranı Düzenle'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            for (final p in platformNet) ...[
              _rateHistory(p.source),
              if (!p.mixed && p.source == 'Trendyol Go' &&
                  p.deductionPercent == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('trendyol-october-reference'),
                    onPressed: () => _editPlatformRate(
                      'Trendyol Go', preset: 38.4),
                    icon: const Icon(Icons.history_outlined, size: 17),
                    label: const Text(
                      'Ekim 2026 ekstre oranını (%38,4) uygula'),
                  ),
                ),
              const SizedBox(height: 4),
            ],
            const SizedBox(height: 8),
            const LedgerNote(
              'Oranlar restoran sözleşmesine ve döneme göre değişebilir. '
              'Yemeksepeti / Migros Yemek bağlantısı yoksa '
              '0 sipariş, gerçekten hiç satış olmadığı anlamına gelmez.'),
          ]),
      const SizedBox(height: 18),
      LayoutBuilder(builder: (context, box) {
        final summary = _sheet('Dönem Özeti',
          subtitle: 'Yerel tahsilat ve platform satış tutarı farklı muhasebe kalemleridir.',
          children: [
            LedgerLine(label: 'Ortalama hazırlık', amount:
              activity.prepAverage == null ? '—' : '${activity.prepAverage} dk'),
            LedgerLine(label: 'İptal / karşılanamadı',
              amount: '${activity.cancellations.length}',
              amountColor: activity.cancellations.isEmpty ? null : Ledger.debit),
            LedgerLine(label: 'Trendyol teslim edilen',
              amount: '${activity.onlineCount}', rule: false),
          ]);
        final top = _sheet('Öne çıkan yerel ürünler',
          subtitle: 'Satış kayıtlarına dayalı ürün dağılımı · Tahsilat değildir.',
          children: [
            if (sorted.isEmpty)
              const Text('Bu tarih aralığında yerel ürün kaydı yok.',
                style: Ledger.small)
            else _productRanking(sorted, take: 5),
          ]);
        return box.maxWidth >= 980
          ? IntrinsicHeight(child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: summary),
                const SizedBox(width: 18),
                Expanded(flex: 5, child: top),
              ]))
          : Column(children: [summary, const SizedBox(height: 18), top]);
      }),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('RAPOR · ${source == 'Tümü' ? 'TÜM KAYNAKLAR' : source.toUpperCase()}',
          style: Ledger.caps),
        const SizedBox(height: 4),
        Text(_periodTitle, style: Ledger.title(30)),
        const SizedBox(height: 14),
        LedgerSheet(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          child: Column(children: [
            _filterRow('DÖNEM', [
              for (final preset in reportPresets)
                _choice(preset, () {
                  final r = reportPreset(preset, DateTime.now());
                  return r.from == from && r.to == to;
                }(), () => setState(() {
                  final r = reportPreset(preset, DateTime.now());
                  from = r.from;
                  to = r.to;
                }), key: ValueKey('report-preset-chip-$preset')),
              TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () async {
                  final now = DateTime.now();
                  final dates = await showDateRangePicker(
                    context: context,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(now.year, now.month, now.day),
                  );
                  if (dates != null)
                    setState(() {
                      from = dates.start.toIso8601String().substring(0, 10);
                      to = dates.end.toIso8601String().substring(0, 10);
                    });
                },
                icon: const Icon(Icons.date_range, size: 18),
                label: const Text('Takvimden Seç'),
              ),
            ]),
            const Padding(padding: EdgeInsets.symmetric(vertical: 6),
              child: LedgerRule(color: Ledger.ruleSoft)),
            _filterRow('KAYNAK', [
              for (final s in const ['Tümü', 'Masa', 'Gel-Al',
                  'Trendyol Go', 'Yemeksepeti', 'Migros Yemek'])
                _choice(s == 'Tümü' ? 'Tüm kaynaklar' : s, source == s,
                  () => setState(() => source = s),
                  key: ValueKey('report-source-$s')),
            ]),
          ]),
        ),
        if (widget.onlineWarning != null) ...[
          const SizedBox(height: 14),
          LedgerNote(widget.onlineWarning!, color: Ledger.amber,
            title: 'Online platform verileri eksik olabilir'),
        ],
        const SizedBox(height: 14),
        LedgerSheet(child: LedgerFigures(minWidth: 170, [
          LedgerFigure('Yerel net tahsilat', formatTry(net), emphasis: true),
          LedgerFigure('Trendyol Go satışları', formatTry(activity.onlineSales),
            foot: '${activity.onlineCount} teslim'),
          LedgerFigure('Yerel iadeler', formatTry(refund),
            color: refund > 0 ? Ledger.debit : Ledger.ink),
          LedgerFigure('Yerel ürün adedi', '$productCount'),
          LedgerFigure('Sipariş sayısı', '${activity.orderCount}'),
        ])),
        const SizedBox(height: 16),
        LedgerTabs(tabs: tabs, selected: tab, keyPrefix: 'report-tab-',
          onSelect: (name) => setState(() => tab = name)),
        const SizedBox(height: 18),
        if (tab == 'Genel Bakış') ...overview,
        if (tab == 'Yoğunluk')
          DemandCharts(
            activity: activity,
            export: () => export('nohut-yogunluk', activity.csv),
          ),
        if (tab == 'Hazırlık Süresi') ...[
          LedgerSheet(child: LedgerFigures([
            LedgerFigure('Ortalama hazırlık',
              activity.prepAverage == null ? '—' : '${activity.prepAverage} dk'),
            LedgerFigure('Ölçülen sipariş', '${activity.prepared.length}'),
            LedgerFigure('En uzun', activity.prepared.isEmpty ? '—'
                : '${activity.prepared.first.$1.inMinutes} dk'),
          ])),
          const SizedBox(height: 16),
          _ReportTable(
            title: 'Tamamlanan Hazırlıklar',
            subtitle: 'En uzun süren üstte · hazır olduğu saat',
            columns: const ['Hazır', 'Sipariş', 'Kaynak', 'Süre'],
            flex: const [3, 2, 2, 2],
            empty: 'Bu dönemde ölçülen hazırlık yok.',
            rows: [
              for (final (duration, order) in activity.prepared)
                [
                  ledgerCell(istanbulStamp(order['readyAt']), color: Ledger.muted),
                  ledgerCell('#${displayOrderNumber(order)}', strong: true),
                  ledgerCell('${order['source']}'),
                  LedgerStatus('${duration.inMinutes} dk',
                    duration.inMinutes >= 20 ? Ledger.debit
                      : duration.inMinutes >= 12 ? Ledger.amber
                      : Ledger.credit),
                ],
            ],
          ),
        ],
        if (tab == 'Trendyol Analitik')
          _sheet('Trendyol Go · Sipariş ve Kurye Analizi',
            subtitle: 'Bu rakamlar yalnızca POS tarafından alınmış platform kayıtlarına dayanır. '
              'Eksik senkronizasyon gerçek sıfır sipariş anlamına gelmez.',
            children: [
              LedgerFigures([
                LedgerFigure('Alınan sipariş', trendyolOrders.length.toString()),
                LedgerFigure('Teslim edilen', trendyolOrders.where((o) =>
                  o['status'] == 'Delivered').length.toString(), color: Ledger.credit),
                LedgerFigure('İptal / karşılanamadı', trendyolOrders.where((o) =>
                  o['status'] == 'Cancelled' || o['status'] == 'UnSupplied').length.toString(),
                  color: Ledger.debit),
                LedgerFigure('Teslim edilen toplam', formatTry(
                  trendyolOrders.where((o) => o['status'] == 'Delivered')
                    .fold<int>(0, (sum, o) => sum + (o['totalCents'] as int? ?? 0)))),
              ]),
              const SizedBox(height: 22),
              const Text('KURYE TAKİP · POS GÖZLEMLERİ', style: Ledger.caps),
              const SizedBox(height: 4),
              for (final (i, row) in const [
                ('nearby', 'Kurye Yaklaşıyor'),
                ('picked_up', 'Kuryeye Teslim Edildi'),
                ('delivered', 'Müşteriye Teslim Edildi'),
              ].indexed)
                LedgerLine(label: row.$2, rule: i < 2,
                  amount: (courierMilestones[row.$1] ?? 0).toString()),
              const SizedBox(height: 6),
              const LedgerNote('Olay saatleri, platformun gerçek olay zamanı değil, '
                'POS tarafından ilk görülen zamandır.'),
              const SizedBox(height: 22),
              const Text('SİPARİŞ YOĞUNLUĞU · SAATLİK', style: Ledger.caps),
              const SizedBox(height: 10),
              _HourBars(counts: [for (var h = 0; h < 24; h++) hourly[h] ?? 0]),
            ]),
        if (tab == 'İptaller')
          _ReportTable(
            title: 'İptal ve Karşılanamayan Siparişler',
            subtitle: '${activity.cancellations.length} kayıt',
            columns: const ['Tarih', 'Sipariş', 'Kaynak', 'Neden'],
            flex: const [3, 2, 2, 6],
            empty: 'Bu dönemde iptal yok.',
            rows: [
              for (final (date, order) in activity.cancellations)
                [
                  ledgerCell(istanbulStamp(date), color: Ledger.muted),
                  ledgerCell('#${displayOrderNumber(order)}', strong: true),
                  ledgerCell('${order['source']}'),
                  ledgerCell(
                    [order['cancelReason'], order['voidReason']]
                        .where((part) => part != null && '$part'.trim().isNotEmpty)
                        .join(' · ')
                        .ifEmpty('Neden girilmemiş'),
                    color: Ledger.debit),
                ],
            ],
          ),
        if (tab == 'Satışlar') ...[
          Builder(builder: (context) {
            final cash = entries.where((e) => e.method == 'Nakit')
                .fold<int>(0, (n, e) => n + e.amount);
            final card = entries.where((e) => e.method == 'Kart')
                .fold<int>(0, (n, e) => n + e.amount);
            return LedgerSheet(child: LedgerFigures(minWidth: 170, [
              LedgerFigure('Nakit (net)', formatTry(cash)),
              LedgerFigure('Kart (net)', formatTry(card)),
              LedgerFigure('İade', formatTry(refund),
                color: refund > 0 ? Ledger.debit : Ledger.ink),
              LedgerFigure('Yerel net tahsilat', formatTry(net), emphasis: true),
              LedgerFigure('Trendyol Go · ${activity.onlineCount} teslim',
                formatTry(activity.onlineSales)),
            ]));
          }),
          const SizedBox(height: 16),
          _ReportTable(
            title: 'Tahsilat Kayıtları',
            subtitle: '${entries.length} kayıt · en yenisi üstte',
            action: FilledButton.icon(
              onPressed: () => export('nohut-tahsilat', ledgerCsv(entries)),
              icon: const Icon(Icons.download, size: 18),
              label: const Text('Tahsilat CSV'),
            ),
            columns: const ['Saat', 'Sipariş', 'Kaynak', 'Yöntem', 'Kaydeden', 'Tutar'],
            flex: const [3, 2, 2, 2, 3, 2],
            empty: 'Bu dönemde tahsilat yok.',
            rows: [
              for (final e in entries.reversed)
                [
                  ledgerCell(istanbulStamp(e.stamp), color: Ledger.muted),
                  ledgerCell('#${displayOrderNumber(mutableOrder(widget.state, e.orderId) ?? {'id': e.orderId})}',
                    strong: true),
                  ledgerCell(e.source),
                  LedgerStatus(e.amount < 0 ? '${e.method} · İade' : e.method,
                    e.amount < 0 ? Ledger.debit
                      : e.method == 'Kart' ? const Color(0xff325577) : Ledger.credit),
                  ledgerCell(e.staff, maxLines: 1),
                  ledgerCell(formatTry(e.amount), figure: true,
                    color: e.amount < 0 ? Ledger.debit : null),
                ],
            ],
          ),
        ],
        if (tab == 'Ürünler')
          _sheet('Yerel Ürün Satışları',
            subtitle: 'Satış kayıtlarına dayalı · tutara göre sıralı',
            action: FilledButton.icon(
              onPressed: () => export('nohut-urunler', salesCsv(sold)),
              icon: const Icon(Icons.download),
              label: const Text('Yerel Ürün Satışları CSV'),
            ),
            children: [
              if (sorted.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(25),
                  child: Text('Bu dönemde yerel ürün satışı yok.',
                    textAlign: TextAlign.center, style: Ledger.small),
                )
              else _productRanking(sorted),
              if (onlineProducts.isNotEmpty) ...[
                const SizedBox(height: 24),
                LedgerTable(
                  columns: const [
                    LedgerColumn('Trendyol Go · Teslim edilen ürünler', flex: 5),
                    LedgerColumn('Adet', flex: 1, end: true),
                  ],
                  rows: [
                    for (final e in onlineProducts) [
                      ledgerCell(e.key),
                      ledgerCell('${e.value} adet', figure: true),
                    ],
                  ],
                ),
              ],
            ]),
        if (tab == 'Mutabakat')
          _sheet('Mutabakat',
            subtitle: 'Geçmiş platform kayıtları · Yalnızca görüntüleme',
            action: FilledButton.icon(
              onPressed: () => export(
                'nohut-mutabakat',
                '\uFEFF${[
                  ['Sipariş', 'Kaynak', 'Brüt', 'İade', 'Komisyon', 'Net', 'Ödeme emri', 'Durum', 'Tarih'],
                  ...finance.map((r) => [r['orderId'], r['source'], r['gross'], r['refund'], r['commission'], r['net'], r['paymentOrderId'], r['paymentStatus'], r['stamp']]),
                ].map((r) => r.map(csvCell).join(',')).join('\r\n')}\r\n',
              ),
              icon: const Icon(Icons.download),
              label: const Text('Mutabakat CSV'),
            ),
            children: [
              LedgerTable(
                columns: const [
                  LedgerColumn('Kaynak · Ödeme emri', flex: 4),
                  LedgerColumn('Durum', flex: 3),
                  LedgerColumn('Net', flex: 2, end: true),
                ],
                empty: 'Bu dönemde mutabakat kaydı yok.',
                rows: [
                  for (final r in finance) [
                    ledgerCell('${r['source']} · ${r['paymentOrderId']}'),
                    ledgerCell('${r['paymentStatus']}', color: Ledger.muted),
                    ledgerCell(formatTry(cents(r['net'])), figure: true),
                  ],
                ],
              ),
            ]),
      ],
    );
  }
}


extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

/// A titled ledger table used by the report tabs.
class _ReportTable extends StatelessWidget {
  const _ReportTable({
    required this.title,
    required this.columns,
    required this.flex,
    required this.rows,
    required this.empty,
    this.subtitle,
    this.action,
  });
  final String title, empty;
  final String? subtitle;
  final Widget? action;
  final List<String> columns;
  final List<int> flex;
  final List<List<Widget>> rows;

  @override
  Widget build(BuildContext context) => LedgerSheet(child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LedgerHead(title: title, subtitle: subtitle, trailing: action, size: 20),
      const SizedBox(height: 12),
      LedgerTable(
        columns: [
          for (final (i, c) in columns.indexed)
            LedgerColumn(c, flex: flex[i],
              end: i == columns.length - 1 && c == 'Tutar'),
        ],
        rows: rows,
        empty: empty,
      ),
    ],
  ));
}

/// 24 flat bars, one per Istanbul hour.
class _HourBars extends StatelessWidget {
  const _HourBars({required this.counts});
  final List<int> counts;

  @override
  Widget build(BuildContext context) {
    final peak = counts.fold<int>(0, (a, b) => a > b ? a : b);
    return Container(
      height: 150,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Ledger.ink))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var h = 0; h < 24; h++)
            Expanded(
              child: Tooltip(
                message: '${h.toString().padLeft(2, '0')}:00 · ${counts[h]} sipariş',
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (counts[h] > 0)
                      Text('${counts[h]}', style: Ledger.figure(10.5)),
                    Container(
                      height: peak == 0 ? 1 : 1 + 100 * counts[h] / peak,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      color: counts[h] == 0 ? Ledger.ruleSoft : NohutBrand.green,
                    ),
                    const SizedBox(height: 4),
                    Text(h % 3 == 0 ? h.toString().padLeft(2, '0') : '',
                      style: Ledger.figure(10, color: Ledger.muted,
                        weight: FontWeight.w400)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
