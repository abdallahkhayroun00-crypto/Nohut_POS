import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'brand.dart';
import 'platform_net.dart';
import 'platform_statement.dart';
import 'pos_logic.dart';
import 'nohut_ui.dart';
import 'notice.dart';

const _red = NohutBrand.danger;

typedef StatementEdit = bool Function(void Function(Json state));

/// Online Siparişler → Yemeksepeti / Migros Yemek: orders imported from the
/// platform's own report. A local archive, not live orders: no accept,
/// print or platform action ever runs from here.
class ImportedStatementArchive extends StatelessWidget {
  const ImportedStatementArchive({super.key, required this.source,
    required this.state, required this.businessDay, required this.history,
    this.selectedDay, this.query = '', this.status = '', this.onEdit});
  final String source;
  final Json state;
  final String businessDay, query, status;
  final bool history;
  final String? selectedDay;
  final StatementEdit? onEdit;

  @override
  Widget build(BuildContext context) {
    final q = query.toLowerCase();
    List<({String day, String stamp, Json row})> pick(bool history) =>
        importedPlatformOrders(state, source).where((entry) {
      final day = entry.day;
      if (!history && day != businessDay) return false;
      // Geçmiş shows every imported order (today included), newest first.
      if (history && (day.compareTo(businessDay) > 0 ||
          (selectedDay != null && selectedDay != day))) return false;
      final orderStatus =
          entry.row['status'] == 'delivered' ? 'Delivered' : 'Cancelled';
      if (history && status.isNotEmpty && status != orderStatus) return false;
      return '${entry.row['id']}'.toLowerCase().contains(q) ||
          importedOrderProducts(entry.row).toLowerCase().contains(q);
    }).toList();
    // Owner 2026-12-21: these platforms send no live orders, so an empty
    // "Bugün" must not hide the imported history: show all of it instead.
    var rows = pick(history);
    final showAll = !history && rows.isEmpty && q.isEmpty &&
        importedPlatformOrders(state, source).isNotEmpty;
    if (showAll) rows = pick(true);
    final all = history || showAll;
    final delivered = rows.where((r) => r.row['status'] == 'delivered').toList();
    final gross = delivered.fold<int>(0, (sum, r) => sum + (r.row['grossCents'] as int));
    final nets = delivered.map((r) => importedOrderNet(state, source, r.day, r.row)).toList();
    final net = nets.every((v) => v != null)
        ? nets.fold<int>(0, (sum, v) => sum + v!.cents) : null;
    final estimated = nets.any((v) => v != null && v.estimated);
    final months = <String, (int, int?, int)>{};
    for (var i = 0; i < delivered.length; i++) {
      final month = delivered[i].day.substring(0, 7);
      final g = delivered[i].row['grossCents'] as int;
      final n = nets[i]?.cents;
      final old = months[month] ?? (0, 0, 0);
      months[month] = (old.$1 + g, old.$2 == null || n == null ? null : old.$2! + n, old.$3 + 1);
    }
    String percent(int part, int whole) => whole == 0 ? ''
        : ' (%${(part * 100 / whole).toStringAsFixed(1).replaceAll('.', ',')})';
    final last = importedPlatformOrders(state, source).firstOrNull;
    return Card(
      key: ValueKey('statement-archive-$source'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: Text('$source · Rapordan Aktarılan Siparişler',
              style: Theme.of(context).textTheme.titleMedium)),
            if (onEdit != null)
              FilledButton.icon(
                key: ValueKey('statement-import-$source'),
                icon: const Icon(Icons.upload_file_outlined, size: 18),
                label: const Text('Rapor Aktar (CSV)'),
                onPressed: () => showDialog<void>(context: context,
                  builder: (_) => PlatformStatementImportDialog(
                    source: source, state: state, onEdit: onEdit!)),
              ),
          ]),
          const SizedBox(height: 4),
          Text('${rows.length} kayıt · ${delivered.length} teslim · '
            '${rows.length - delivered.length} iptal'),
          Wrap(spacing: 16, runSpacing: 4, children: [
            Text('Brüt ${formatTry(gross)}', key: ValueKey('archive-gross-$source'),
              style: const TextStyle(fontWeight: FontWeight.w700)),
            if (net != null) Text('Kesinti ${formatTry(gross - net)}${percent(gross - net, gross)}',
              key: ValueKey('archive-deduction-$source'),
              style: const TextStyle(fontWeight: FontWeight.w700, color: _red)),
            Text(net == null ? 'Net: Finans\'ta $source oranı yok'
                : '${estimated ? 'Net ≈' : 'Net'} ${formatTry(net)}',
              key: ValueKey('archive-net-$source'),
              style: const TextStyle(fontWeight: FontWeight.w800, color: NohutBrand.green)),
          ]),
          Text(source == 'Migros Yemek'
              ? 'Migros kuryesiyle teslim. Net, Finans\'taki Migros Yemek kesinti oranıyla hesaplanır.'
              : 'Yemeksepeti kuryesi: rapordaki Tahmini Kazanç. Kendi kuryemiz (Restoran Teslimatlı): Finans\'taki Yemeksepeti oranı.',
            style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
          if (all && months.length > 1) ...[
            const SizedBox(height: 6),
            for (final m in (months.keys.toList()..sort((a, b) => b.compareTo(a))))
              Text('$m · ${months[m]!.$3} sipariş · Brüt ${formatTry(months[m]!.$1)}'
                '${months[m]!.$2 == null ? '' : ' · Kesinti ${formatTry(months[m]!.$1 - months[m]!.$2!)} · Net ${formatTry(months[m]!.$2!)}'}',
                key: ValueKey('archive-month-$source-$m'),
                style: const TextStyle(fontSize: 12)),
          ],
          if (showAll)
            const Text('Bugün aktarılan sipariş yok · tüm aktarılan siparişler gösteriliyor.',
              key: ValueKey('archive-show-all'),
              style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
          Text(last == null
              ? 'Henüz rapor aktarılmadı. $source partner panelinden sipariş raporunu CSV olarak indirip buradan seçin.'
              : 'Son aktarılan sipariş: ${last.day} ${last.row['time']} · '
                'Canlı sipariş değildir; yazdırma veya platform işlemi yapılmaz.',
            style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
          if (unfinishedImportDays(state, source, businessDay) case final late when late.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8), child: NohutNote(
              '${late.take(3).join(', ')} raporu gün bitmeden alınmıştı. Eksik sipariş kalmaması için o günü yeniden aktarın.',
              title: 'Raporu tamamlayın', textKey: ValueKey('archive-unfinished-$source'))),
          const Divider(),
          if (rows.isEmpty)
            const Padding(padding: EdgeInsets.all(12),
              child: Text('Bu filtrede aktarılan sipariş yok.'))
          else SizedBox(height: (rows.length * 90.0).clamp(68.0, 540.0).toDouble(),
            child: ListView.builder(itemCount: rows.length, itemBuilder: (context, i) {
              final entry = rows[i];
              final row = entry.row;
              final id = row['id'] as String;
              final cancelled = row['status'] != 'delivered';
              final products = importedOrderProducts(row);
              return ListTile(
                key: ValueKey('archive-detail-$id'),
                onTap: () => showImportedOrderDetails(context, source, entry.day, row),
                isThreeLine: true,
                leading: Icon(cancelled ? Icons.cancel_outlined : Icons.check_circle_outline,
                  color: cancelled ? _red : NohutBrand.green),
                title: Text(id),
                subtitle: Text('${entry.day} ${row['time']} · '
                  '${cancelled ? 'İptal Edildi' : 'Teslim Edildi'}'
                  '${products.isEmpty ? '' : '\n$products'}',
                  maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Column(mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text('Brüt ${formatTry(row['grossCents'] as int)}'),
                      if (cancelled)
                        const Text('Satışa eklenmez', style: TextStyle(fontWeight: FontWeight.w700))
                      else if (importedOrderNet(state, source, entry.day, row) case final n?) ...[
                        Text('Kesinti ${formatTry((row['grossCents'] as int) - n.cents)}',
                          style: const TextStyle(fontSize: 12, color: _red)),
                        Text('${n.estimated ? 'Net ≈' : 'Net'} ${formatTry(n.cents)}',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      ],
                    ]),
                  if (onEdit != null && history) IconButton(
                    key: ValueKey('archive-exclude-$id'), tooltip: 'Kayıttan çıkar',
                    icon: const Icon(Icons.delete_outline, color: _red),
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Aktarılan Siparişi Çıkar'),
                          content: Text('$id günlük toplamdan çıkarılacak. Önceki değer geçmişte korunur.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
                            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Çıkar')),
                          ],
                        ));
                      if (confirmed == true && context.mounted) {
                        onEdit!((db) => excludeImportedPlatformOrder(db, source: source,
                          day: entry.day, id: id, expectedUpdatedAt: entry.stamp));
                      }
                    }),
                ]),
              );
            })),
        ],
      )),
    );
  }
}

/// Choose a partner-panel CSV, preview the totals and import atomically.
class PlatformStatementImportDialog extends StatefulWidget {
  const PlatformStatementImportDialog({super.key, required this.source,
    required this.state, required this.onEdit, this.pickFile});
  final String source;
  final Json state;
  final StatementEdit onEdit;
  /// Test seam: returns the CSV text, or null when cancelled.
  final Future<String?> Function()? pickFile;
  @override
  State<PlatformStatementImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<PlatformStatementImportDialog> {
  PlatformStatement? preview;
  String? snapshot, error, fileName;
  bool replace = false, loading = false, complete = false;
  final pasted = TextEditingController();

  @override
  void dispose() {
    pasted.dispose();
    super.dispose();
  }

  /// Migros Yemek has no CSV export: the "Geçmiş Siparişler" list is copied
  /// from the partner panel and pasted here.
  void readPasted() {
    setState(() { error = null; preview = null; replace = false; complete = false; });
    try {
      final parsed = PlatformStatement.parseMigrosText(pasted.text);
      setState(() { preview = parsed; snapshot = parsed.snapshot(widget.state); fileName = null; });
    } on FormatException catch (e) {
      setState(() { error = e.message; });
    }
  }

  Future<String?> _readFile() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'CSV', extensions: ['csv', 'txt']),
    ]);
    if (file == null) return null;
    fileName = file.name;
    if (await file.length() > 5000000) {
      throw const FormatException('Dosya çok büyük (en fazla 5 MB).');
    }
    final bytes = await file.readAsBytes();
    return decodeReportBytes(bytes);
  }

  Future<void> choose() async {
    setState(() { loading = true; error = null; preview = null; replace = false; complete = false; });
    try {
      final text = await (widget.pickFile ?? _readFile)();
      if (text == null) return;
      final parsed = PlatformStatement.parse(text, source: widget.source,
          ownCourierDeduction: (day) =>
              deliveryDeductionPercent(widget.state, widget.source, day: day));
      if (!mounted) return;
      setState(() { preview = parsed; snapshot = parsed.snapshot(widget.state); });
    } catch (e) {
      if (mounted) {
        setState(() { error = e is FormatException ? e.message : 'Dosya okunamadı.'; });
      }
    } finally {
      if (mounted) setState(() { loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = preview;
    final conflicts = p?.existingDays(widget.state) ?? 0;
    final unchanged = p?.unchangedDays(widget.state) ?? 0;
    final days = p?.sortedDays ?? const <String>[];
    final nothingNew = p != null && unchanged == days.length;
    return AlertDialog(
      title: Text('${widget.source} · Rapor Aktar'),
      content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.source == 'Yemeksepeti'
            ? 'Yemeksepeti partner panelinden "Siparişler" raporunu (orderDetails) CSV olarak indirip seçin. Ara Toplam brüt, Tahmini Kazanç net olarak kullanılır.'
            : 'Migros Yemek partner panelinden sipariş raporunu CSV olarak indirip seçin. Excel (.xlsx) ise Excel\'de "Farklı Kaydet > CSV (virgülle ayrılmış)" yapın. Sipariş No, Tarih, Durum ve Tutar sütunları gerekir; hakediş/net sütunu varsa net olarak kullanılır.'),
          const SizedBox(height: 4),
          const Text('İptal edilen siparişler kayıtta görünür ama satışa eklenmez. Aynı dosya iki kez aktarılırsa siparişler çift sayılmaz.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('statement-pick'),
            onPressed: loading ? null : choose,
            icon: const Icon(Icons.folder_open_outlined),
            label: Text(fileName ?? 'CSV Dosyası Seç')),
          if (widget.source == 'Migros Yemek') ...[
            const SizedBox(height: 12),
            const Text('veya panelden sipariş listesini kopyalayıp yapıştırın ("Sipariş No: …, Tutar: … TL"):',
              style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('statement-paste'),
              controller: pasted, minLines: 4, maxLines: 8,
              decoration: const InputDecoration(border: OutlineInputBorder(),
                hintText: 'Sipariş No:\n1545389955\n20.12.2026, 17:19\n…\nTutar:210,00 TL')),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              key: const ValueKey('statement-paste-read'),
              onPressed: loading ? null : readPasted,
              icon: const Icon(Icons.content_paste_go_outlined),
              label: const Text('Yapıştırılan Metni Oku')),
          ],
          if (p != null) ...[
            const SizedBox(height: 12),
            Text(days.length == 1 ? days.first : '${days.first} – ${days.last}',
              style: const TextStyle(fontWeight: FontWeight.w800)),
            Text('${days.length} gün · ${p.delivered.length} teslim · '
              '${p.rows.length - p.delivered.length} iptal'),
            Text('Brüt: ${formatTry(p.grossCents)}'),
            Text(p.netCents == null
                ? 'Raporda net sütunu yok: net, Finans\'taki kesinti oranıyla tahmin edilir.'
                : 'Platform neti: ${formatTry(p.netCents!)}',
              style: const TextStyle(fontWeight: FontWeight.w800)),
            if (p.ownCourierOrders > 0) Text(
              key: const ValueKey('statement-own-courier'),
              p.ownCourierWithoutRate > 0
                ? '${p.ownCourierOrders} sipariş kendi kuryemizle (Restoran Teslimatlı). Finans\'ta Yemeksepeti kesinti oranı olmadığı için ${p.ownCourierWithoutRate} siparişte rapordaki net kullanıldı; kurye maliyeti düşülmedi.'
                : '${p.ownCourierOrders} sipariş kendi kuryemizle (Restoran Teslimatlı): rapordaki net yalnız Yemeksepeti kesintisini içerdiği için Finans oranı (%${p.ownCourierRates.map((r) => r.toStringAsFixed(r == r.roundToDouble() ? 0 : 1)).join(', %')}) uygulandı.',
              style: const TextStyle(fontSize: 12, color: NohutBrand.muted)),
            if (p.today != null) Padding(padding: const EdgeInsets.only(top: 8), child: NohutNote(
              [
                if (p.todayOpen > 0) '${p.todayOpen} sipariş henüz tamamlanmadı, şimdilik eklenmeyecek.',
                if (p.todayTaken > 0) '${p.todayTaken} sipariş panelde "Alındı" (kendi kuryemiz): satış sayılacak.',
                'Gün bitince aynı raporu yeniden aktarın; siparişler çift sayılmaz.',
              ].join(' '),
              title: 'Bugün şu ana kadar', textKey: const ValueKey('statement-today'), tone: NoticeTone.info)),
            if (unchanged > 0) Text(nothingNew
                ? 'Bu rapor zaten aynen aktarılmış. Değişecek bir şey yok.'
                : '$unchanged gün zaten aynen aktarılmış; atlanacak.',
              style: const TextStyle(color: NohutBrand.muted)),
            if (!nothingNew) CheckboxListTile(
              key: const ValueKey('statement-complete'),
              contentPadding: EdgeInsets.zero, value: complete,
              title: Text('Dosya bu günlerin ${p.today != null ? 'şu ana kadarki ' : ''}tüm ${widget.source} siparişlerini içeriyor. Bu günlerin ${widget.source} cirosu bu rapora göre hesaplanacak.'),
              onChanged: (v) => setState(() => complete = v ?? false)),
            if (conflicts > 0) CheckboxListTile(
              key: const ValueKey('statement-replace'),
              contentPadding: EdgeInsets.zero, value: replace,
              title: Text('$conflicts günde elle girilmiş veya önceki bir kayıt var. Rapordakiyle değiştir (eski değer geçmişte korunur).'),
              onChanged: (v) => setState(() => replace = v ?? false)),
          ],
          if (error != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(error!, key: const ValueKey('statement-error'),
              style: const TextStyle(color: _red))),
          const SizedBox(height: 8),
          const Text('Genel Bakış, satış grafiği, Raporlar ve Online Siparişler arşivi güncellenir. Kasa, ödemeler ve bulut değişmez.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context),
          child: Text(nothingNew ? 'Kapat' : 'Vazgeç')),
        if (!nothingNew) FilledButton(
          key: const ValueKey('statement-apply'),
          onPressed: p == null || !complete || (conflicts > 0 && !replace) || loading
            ? null : () {
              final ok = widget.onEdit((db) => p.apply(db,
                expectedSnapshot: snapshot!, replaceExisting: replace));
              if (ok && mounted) {
                Navigator.pop(context);
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(noticeBar('${p.delivered.length} ${widget.source} siparişi aktarıldı.'));
              }
            }, child: const Text('İçe Aktar')),
      ],
    );
  }
}

/// Net of one imported, delivered order: the report's own net when it has
/// one, otherwise the Finans deduction rate of that day (estimated).
({int cents, bool estimated})? importedOrderNet(
    Json state, String source, String day, Json row) {
  final net = row['netCents'], gross = row['grossCents'];
  if (gross is! int) return null;
  if (net is int) return (cents: net, estimated: false);
  final rate = deliveryDeductionPercent(state, source, day: day);
  if (rate == null) return null;
  return (cents: gross - (gross * rate / 100).round(), estimated: true);
}

/// Reports saved by Excel on Turkish Windows are often Windows-1254, not
/// UTF-8. Decode UTF-8 when valid, otherwise map the Turkish code page.
String decodeReportBytes(List<int> bytes) {
  try {
    return const Utf8Decoder().convert(bytes);
  } on FormatException {
    const turkish = {0xD0: 'Ğ', 0xDD: 'İ', 0xDE: 'Ş', 0xF0: 'ğ', 0xFD: 'ı',
      0xFE: 'ş', 0x80: '€', 0xA0: '\u00a0'};
    return String.fromCharCodes(bytes.map((b) => b < 0x80 ? b
        : (turkish[b]?.codeUnitAt(0) ?? b)));
  }
}

/// Read-only facts of one imported order, as the platform reported them.
Future<void> showImportedOrderDetails(BuildContext context, String source,
    String day, Json row) => showDialog<void>(context: context, builder: (ctx) {
  final details = row['reportDetails'];
  final facts = details is Map ? details : const <String, dynamic>{};
  final cancelled = row['status'] == 'cancelled';
  final products = importedOrderProducts(row);
  const labels = <String, String>{
    'deliveryType': 'Teslimat türü',
    'paymentType': 'Ödeme Türü',
    'paymentMethod': 'Ödeme Yöntemi',
    'acceptedAt': 'Kabul Edilme Zamanı',
    'readyAt': 'Hazır Olma Zamanı',
    'courierArrivedAt': 'Kuryenin Restorana Yaklaştığı Zaman',
    'deliveredAt': 'Teslim Edilme Zamanı',
    'cancelledAt': 'İptal Edilme Zamanı',
    'commissionCents': 'Komisyon',
    'taxFeeCents': 'Vergi ücreti',
    'discountCents': 'Toplam indirim',
    'waitingFeeCents': 'Sipariş Bekleme Gecikme Bedeli',
    'cancellationFeeCents': 'Önlenebilir iptal ücreti',
  };
  Widget fact(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Text(label, style: const TextStyle(color: NohutBrand.muted))),
      const SizedBox(width: 12),
      Flexible(child: Text(value, textAlign: TextAlign.right,
        style: const TextStyle(fontWeight: FontWeight.w600))),
    ]),
  );
  return AlertDialog(
    title: Text('$source · Sipariş Detayı'),
    content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min,
      children: [
        SelectableText('${row['id']}', style: const TextStyle(fontWeight: FontWeight.w800)),
        fact('Tarih / Saat', '$day ${row['time']}'),
        fact('Durum', cancelled ? 'İptal Edildi (satışa eklenmez)' : 'Teslim Edildi'),
        const Divider(),
        const Text('Sipariş ürünleri', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        if (products.isEmpty)
          const Text('Raporda ürün bilgisi yok.', style: TextStyle(color: NohutBrand.muted))
        else SelectableText(products, key: const ValueKey('imported-order-products')),
        const Divider(height: 24),
        fact('Brüt', formatTry(row['grossCents'] as int)),
        fact('Platform neti', cancelled || row['netCents'] is! int
            ? '—' : formatTry(row['netCents'] as int)),
        for (final entry in labels.entries)
          if (facts[entry.key] is String || facts[entry.key] is int)
            fact(entry.value, facts[entry.key] is int
              ? formatTry(facts[entry.key] as int) : facts[entry.key] as String),
        const SizedBox(height: 12),
        const Text('Veriler platform raporundan alınmıştır. Platform neti banka ödemesi değildir.',
          style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
      ],
    ))),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Kapat'))],
  );
});
