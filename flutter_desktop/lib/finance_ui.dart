import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:nohut_core/report_period.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'finance_logic.dart';
import 'finance_pdf.dart';
import 'market_prices.dart';
import 'operations_ui.dart' show askFields, EditState;
import 'payroll.dart' show payrollWeek;
import 'workforce.dart' show istanbulDayOfInstant;
import 'order_reporting.dart';
import 'staff_stats.dart';
import 'pos_logic.dart';

/// Owner-facing operational finance UI. This is a local management estimate,
/// not a fiscal invoice, bank transfer, inventory/COGS, or tax calculation.
class FinancePanel extends StatefulWidget {
  const FinancePanel({
    super.key, required this.state, required this.edit, this.onlineWarning,
    this.onOpenMarketTracking,
  });
  final Json state;
  final EditState edit;
  final String? onlineWarning;
  final VoidCallback? onOpenMarketTracking;

  @override
  State<FinancePanel> createState() => _FinancePanelState();
}

class _FinancePanelState extends State<FinancePanel> {
  String tab = 'Genel Bakış';
  String month = _today().substring(0, 7);
  String day = _today();
  String week = weekStartOf(_today());
  bool _pdfBusy = false;

  static String _today() => istanbulDay(DateTime.now().toUtc());
  static String _try(double value) => value.toStringAsFixed(2);
  static String _tl(int cents) => (cents / 100).toStringAsFixed(2);
  static String _quantity(int milli) {
    var text = (milli / 1000).toStringAsFixed(3);
    while (text.contains('.') && text.endsWith('0')) {
      text = text.substring(0, text.length - 1);
    }
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
    return text;
  }

  static double _decimal(String value, {bool allowZero = false}) {
    final n = double.tryParse(value.trim().replaceAll(',', '.'));
    if (n == null || !n.isFinite || n < (allowZero ? 0 : 0.001) ||
        n > 100000000) {
      throw const FormatException('Miktar veya fiyat geçersiz.');
    }
    return n;
  }
  static int _price(String text, {bool allowZero = false}) {
    final v = _decimal(text, allowZero: allowZero);
    final cents = (v * 100).round();
    if (cents == 0 && !allowZero) {
      throw const FormatException('Fiyat en az 0,01 ₺ olmalı.');
    }
    return cents;
  }
  static int _qty(String text) {
    final milli = (_decimal(text) * 1000).round();
    if (milli < 1) throw const FormatException('Miktar 0 olamaz.');
    return milli;
  }

  void _shiftMonth(int delta) {
    final d = DateTime.parse(month + '-01');
    final next = DateTime(d.year, d.month + delta);
    setState(() {
      month = next.toIso8601String().substring(0, 7);
    });
  }

  void _shiftDay(int delta) {
    final d = DateTime.parse(day).add(Duration(days: delta));
    setState(() => day = d.toIso8601String().substring(0, 10));
  }

  void _shiftWeek(int delta) {
    final d = DateTime.parse(week).add(Duration(days: delta * 7));
    setState(() => week = d.toIso8601String().substring(0, 10));
  }

  Future<void> _exportPdfReport() async {
    if (_pdfBusy) return;
    var selected = 'Bu Ay';
    var range = ReportPeriod.preset(selected);
    String? error;
    final request = await showDialog<ReportPeriod>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, redraw) => AlertDialog(
          title: const Text('Tam Yönetim Raporu · Tek PDF'),
          content: SizedBox(width: 460, child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Tüm finans, personel, masa, sipariş, ürün, online satış, '
                  'malzeme ve kasa bilgileri tek A4 PDF dosyasında.'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(key: ValueKey('report-preset-' + selected), initialValue: selected,
                  decoration: const InputDecoration(labelText: 'Rapor dönemi'),
                  isExpanded: true,
                  items: [for (final p in ReportPeriod.presets)
                    DropdownMenuItem(value: p, child: Text(p))],
                  onChanged: (v) => redraw(() {
                    selected = v ?? 'Bu Ay';
                    if (selected != 'Özel Tarih') range = ReportPeriod.preset(selected);
                    error = null;
                  })),
                const SizedBox(height: 12),
                for (final start in [true, false])
                  OutlinedButton.icon(
                    icon: const Icon(Icons.calendar_today_outlined),
                    label: Text((start ? 'Başlangıç: ' : 'Bitiş: ') +
                      (start ? range.from : range.to)),
                    onPressed: () async {
                      final d = await showDatePicker(context: context,
                        initialDate: ReportPeriod.parse(start ? range.from : range.to),
                        firstDate: DateTime(2000), lastDate: ReportPeriod.today());
                      if (d != null && context.mounted) redraw(() {
                        selected = 'Özel Tarih';
                        range = ReportPeriod(start ? ReportPeriod.day(d) : range.from,
                          start ? range.to : ReportPeriod.day(d));
                        error = null;
                      });
                    }),
                const Text('Yöneticiye özel: personel maaşları ve işletme bilgileri içerir. '
                  'Kısmi ay giderleri ve manuel aylık gelirler ayrı gösterilir.',
                  style: TextStyle(color: Color(0xffa25b39), fontSize: 12)),
                if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
              ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Vazgeç')),
            FilledButton.icon(key: const ValueKey('finance-pdf-create'),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Tek PDF Oluştur'),
              onPressed: () {
                try {
                  range.validate();
                  Navigator.pop(dialogContext, range);
                } on FormatException catch (e) {
                  redraw(() => error = e.message);
                }
              }),
          ],
        )),
    );
    if (request == null || !mounted) return;
    try {
      final location = await getSaveLocation(
        suggestedName: request.fileName,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'PDF', extensions: ['pdf']),
        ],
      );
      if (location == null || !mounted) return;
      var outputPath = location.path;
      if (!outputPath.toLowerCase().endsWith('.pdf')) {
        outputPath += '.pdf';
      }
      final output = File(outputPath);
      if (await output.exists()) {
        if (!mounted) return;
        final overwrite = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Dosya zaten var'),
            content: const Text(
              'Seçtiğiniz PDF dosyası mevcut. '
              'Üzerine yazmak istediğinize emin misiniz?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Vazgeç')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Üzerine Yaz')),
            ],
          ),
        );
        if (overwrite != true || !mounted) return;
      }
      setState(() => _pdfBusy = true);
      final pdfBytes = await generateManagementPdf(widget.state, request);
      await output.writeAsBytes(pdfBytes, flush: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('PDF kaydedildi: ' + output.path),
        duration: const Duration(seconds: 6),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('PDF oluşturulamadı: $e'),
        duration: const Duration(seconds: 6),
      ));
    } finally {
      if (mounted) setState(() => _pdfBusy = false);
    }
  }

  Widget _heading(String text, {Widget? action, String? kicker}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: LedgerHead(kicker: kicker, title: text, trailing: action, size: 21),
  );

  Widget _notice(String message, {Color color = Ledger.kicker, String? title}) =>
      LedgerNote(message, color: color, title: title);

  void _error(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  static Color _marketAccent(String brand) => switch (brand) {
    'BİM' => const Color(0xffCA283C),
    'A101' => const Color(0xff1686B5),
    'Hakmar' => const Color(0xff268052),
    'Şok' => const Color(0xffC98A00),
    _ => const Color(0xff6F7180),
  };

  Widget _marketBadge(String brand) => LedgerStatus(brand, _marketAccent(brand));

  Future<String?> _chooseMaterialMarket() => showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Önce Marketi Seçin'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Bugünkü malzemeleri nereden aldınız?',
              style: TextStyle(color: NohutBrand.muted)),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final store in materialStores)
                  SizedBox(
                    width: 190,
                    height: 66,
                    child: OutlinedButton(
                      key: ValueKey('finance-store-$store'),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _marketAccent(store)
                          .withValues(alpha: 0.09),
                        side: BorderSide(
                          color: _marketAccent(store).withValues(alpha: 0.6),
                          width: 1.5),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13)),
                      ),
                      onPressed: () => Navigator.pop(ctx, store),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(store == 'Diğer'
                            ? Icons.add_business_outlined
                            : Icons.storefront_outlined,
                            color: _marketAccent(store)),
                          const SizedBox(width: 8),
                          Text(store, style: TextStyle(
                            color: _marketAccent(store),
                            fontSize: 17, fontWeight: FontWeight.w900)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx),
          child: const Text('Vazgeç')),
      ],
    ),
  );

  Future<void> _materialForm([Json? existing]) async {
    final selected = existing == null
        ? await _chooseMaterialMarket()
        : materialPurchaseStore(existing);
    if (selected == null || !mounted) return;
    String selectedStore = selected;
    final tracked = trackedMarketProducts(widget.state);
    final byKey = <String, Json>{
      for (final p in tracked)
        if ((p['key'] ?? '').toString().isNotEmpty)
          p['key'].toString(): p,
    };
    String chosen = existing?['marketKey'] is String &&
      byKey.containsKey(existing!['marketKey']) ?
      existing['marketKey'] as String : '__manual__';
    String unit = (existing?['unit'] ?? 'kg').toString();
    String method = (existing?['paymentMethod'] ?? 'Nakit').toString();
    final date = TextEditingController(text: (existing?['date'] ?? day).toString());
    final name = TextEditingController(text: (existing?['title'] ?? '').toString());
    final quantity = TextEditingController(text: existing == null ?
      '1' : _quantity(existing['quantityMilli'] as int));
    final price = TextEditingController(text: existing == null ?
      '' : _tl(existing['pricePerUnitCents'] as int));
    String discountType = (existing?['discountType'] ?? 'Yok').toString();
    if (!materialDiscountTypes.contains(discountType)) discountType = 'Yok';
    final discount = TextEditingController(text:
      existing?['discountValue'] is int && discountType != 'Yok'
        ? _tl(existing!['discountValue'] as int) : '0');
    final notes = TextEditingController(text: (existing?['note'] ?? '').toString());
    final search = TextEditingController();
    final otherStore = TextEditingController(text: selectedStore == 'Diğer' &&
      existing != null ? (existing['market'] ?? '').toString() : '');
    String? error;
    var onlineBusy = false;
    var onlineStatus = '';
    var sourceNeedsSetup = false;
    var dialogOpen = true;
    List<MarketQuote> onlineResults = <MarketQuote>[];
    Map<String, String> onlineStoreIds = <String, String>{};
    void selectQuote(String key) {
      chosen = key;
      final item = byKey[key];
      if (item == null) return;
      final quote = marketUnitQuote(item);
      name.text = (item['title'] ?? '').toString();
      if (selectedStore == 'Diğer') {
        otherStore.text = (item['market'] ?? '').toString();
      }
      if (quote == null) {
        price.clear();
      } else {
        unit = quote.unit;
        price.text = _tl(quote.priceCents);
      }
    }

    Future<void> searchUntracked(StateSetter updateDialog) async {
      if (onlineBusy || !dialogOpen || !mounted) return;
      final query = search.text.trim();
      final store = selectedStore;
      void notify(String message, {bool setup = false}) {
        if (!dialogOpen || !mounted) return;
        updateDialog(() {
          onlineStatus = message;
          sourceNeedsSetup = setup;
          onlineResults = <MarketQuote>[];
          onlineStoreIds = <String, String>{};
        });
      }
      if (query.length < 2) {
        notify('Kaynakta aramak için en az 2 harf yazın.');
        return;
      }
      if (store == 'Diğer') {
        notify('Diğer marketler için bağlı bir fiyat kaynağı yok. '
          'Manuel Ürün Ekle ile alış kaydedebilirsiniz.');
        return;
      }
      final settings = marketPriceState(widget.state);
      if (settings['enabled'] != true) {
        notify('Market fiyat kaynağı etkin değil. Market Fiyat Takibi '
          '→ Kaynak Ayarları bölümünden etkinleştirin.', setup: true);
        return;
      }
      final matches = settings['storeMatches'];
      final sources = <(MarketStorePlace, String, String)>[];
      if (matches is Map) {
        for (final place in nohutStorePlaces.where(
            (p) => materialStoreFromBrand(p.market) == store)) {
          final raw = matches[place.id];
          if (raw is! Map ||
              raw['confirmed'] != true ||
              (raw['googleMapsFeatureId'] ?? '').toString() !=
                place.googleMapsFeatureId) continue;
          final depotId = (raw['depotId'] ?? '').toString();
          final market = (raw['market'] ?? '').toString();
          if (depotId.isEmpty ||
              marketBrandKey(market) != marketBrandKey(place.market)) {
            continue;
          }
          sources.add((place, depotId, market));
        }
      }
      if (sources.isEmpty) {
        notify('Bu marketin doğrulanmış fiyat kaynağı şubesi yok. '
          'Önce Market Fiyat Takibi › Şubeyi Eşleştir.', setup: true);
        return;
      }
      updateDialog(() {
        onlineBusy = true;
        sourceNeedsSetup = false;
        onlineStatus = 'Kaynakta ürün aranıyor…';
        onlineResults = <MarketQuote>[];
        onlineStoreIds = <String, String>{};
      });
      final client = MarketPriceClient();
      final found = <MarketQuote>[];
      final sourceIds = <String, String>{};
      String? firstError;
      try {
        for (final source in sources) {
          // Only operator-confirmed depot IDs, never Google Maps location IDs.
          try {
            final quotes = await client.search(
              keywords: query,
              depotId: source.$2,
              market: source.$3,
              latitude: source.$1.latitude,
              longitude: source.$1.longitude,
              distance: 4,
            );
            for (final quote in quotes) {
              if (sourceIds.containsKey(quote.key)) continue;
              found.add(quote);
              sourceIds[quote.key] = source.$1.id;
            }
          } catch (e) {
            firstError ??= e.toString();
          }
        }
      } finally {
        client.close();
      }
      if (!dialogOpen || !mounted) return;
      updateDialog(() {
        onlineBusy = false;
        if (store != selectedStore || query != search.text.trim()) {
          onlineResults = <MarketQuote>[];
          onlineStoreIds = <String, String>{};
          onlineStatus = '';
          return;
        }
        onlineResults = found;
        onlineStoreIds = sourceIds;
        onlineStatus = found.isNotEmpty
          ? 'Ürün ambalajını ve şubesini kontrol edin; '
            'Takip Et ile Market Fiyat Takibi listesine ekleyin.'
          : firstError != null
            ? 'Fiyat sorgusu başarısız: $firstError. '
              'Ürün yine de manuel eklenebilir.'
            : 'Kaynakta eşleşen ürün bulunamadı. '
              'Bu, ürün stokta yok demek değildir.';
      });
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, changeDialog) {
          int? total, subtotal, discountAmount;
          try {
            final count = _qty(quantity.text);
            final rate = _price(price.text);
            subtotal = materialTotalCents(count, rate);
            final value = discountType == 'Yok' ? 0 :
              _price(discount.text, allowZero: true);
            discountAmount = materialDiscountCents(
              subtotal, discountType, value);
            total = subtotal - discountAmount;
          } on FormatException { /* show blank total while typing */ }
          final market = byKey[chosen];
          final products = marketTrackedForMaterial(widget.state,
            selectedStore, query: search.text);
          final activeOnline = onlineResults.where((q) =>
            materialStoreFromBrand(q.market) == selectedStore).toList();
          return AlertDialog(
            title: Text(existing == null ?
              'Günlük Malzeme Alımı' : 'Malzeme Kaydını Düzenle'),
            content: SizedBox(
              width: 530,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Market · Önce seçildi',
                      style: TextStyle(color: NohutBrand.muted, fontSize: 12)),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: [
                        for (final store in materialStores)
                          ChoiceChip(
                            key: ValueKey('finance-store-chip-$store'),
                            label: Text(store),
                            avatar: store == selectedStore
                              ? Icon(Icons.check, size: 16,
                                  color: _marketAccent(store))
                              : null,
                            selected: selectedStore == store,
                            selectedColor: _marketAccent(store)
                              .withValues(alpha: 0.15),
                            side: BorderSide(
                              color: _marketAccent(store).withValues(
                                alpha: selectedStore == store ? 0.85 : 0.32)),
                            labelStyle: TextStyle(
                              color: _marketAccent(store),
                              fontWeight: FontWeight.w800),
                            onSelected: (_) => changeDialog(() {
                              if (store == selectedStore) return;
                              selectedStore = store;
                              chosen = '__manual__';
                              search.clear();
                              name.clear();
                              price.clear();
                              otherStore.clear();
                              unit = 'kg';
                              onlineResults = <MarketQuote>[];
                              onlineStoreIds = <String, String>{};
                              onlineStatus = '';
                              sourceNeedsSetup = false;
                              error = null;
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('finance-material-search'),
                      controller: search,
                      onChanged: (_) => changeDialog(() {
                        onlineResults = <MarketQuote>[];
                        onlineStoreIds = <String, String>{};
                        onlineStatus = '';
                        sourceNeedsSetup = false;
                      }),
                      decoration: InputDecoration(
                        labelText: '$selectedStore · Ürün Ara',
                        hintText: 'Malzeme adı yazın…',
                        prefixIcon: Icon(Icons.search,
                          color: _marketAccent(selectedStore)),
                        suffixIcon: search.text.isEmpty ? null :
                          IconButton(
                            tooltip: 'Aramayı temizle',
                            onPressed: () => changeDialog(search.clear),
                            icon: const Icon(Icons.close)),
                        filled: true,
                        fillColor: _marketAccent(selectedStore)
                          .withValues(alpha: 0.045),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: _marketAccent(selectedStore)
                              .withValues(alpha: 0.55),
                            width: 1.3)),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: _marketAccent(selectedStore),
                            width: 2)),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(maxHeight: 195),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: _marketAccent(selectedStore)
                            .withValues(alpha: 0.22)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          ListTile(
                            key: const ValueKey('finance-manual-material'),
                            dense: true,
                            leading: Icon(Icons.edit_note,
                              color: _marketAccent(selectedStore)),
                            title: const Text('Manuel Ürün Ekle'),
                            subtitle: const Text(
                              'Listede yoksa adı, miktarı ve fiyatı yazın'),
                            selected: chosen == '__manual__',
                            onTap: () => changeDialog(() {
                              chosen = '__manual__';
                              name.clear();
                              price.clear();
                              unit = 'kg';
                            }),
                          ),
                          if (products.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(12),
                              child: Text(
                                'Bu markette eşleşen takip ürünü yok. '
                                'Manuel Ürün Ekle kullanabilirsiniz.',
                                style: TextStyle(
                                  color: NohutBrand.muted, fontSize: 12)),
                            ),
                          for (final item in products.take(30))
                            ListTile(
                              key: ValueKey('finance-market-product-' +
                                (item['key'] ?? '').toString()),
                              dense: true,
                              selected: chosen == item['key'],
                              selectedTileColor: _marketAccent(selectedStore)
                                .withValues(alpha: 0.08),
                              leading: _marketBadge(selectedStore),
                              title: Text((item['title'] ?? '').toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                (item['depotName'] ?? '').toString() + ' · ' +
                                (item['unit'] ?? '').toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                              trailing: Text(item['priceCents'] is int
                                ? formatTry(item['priceCents'] as int)
                                : 'Fiyat yok',
                                style: TextStyle(
                                  color: _marketAccent(selectedStore),
                                  fontWeight: FontWeight.w700)),
                              onTap: () => changeDialog(() {
                                selectQuote(item['key'].toString());
                              }),
                            ),
                          if (products.length > 30)
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Text(products.length.toString() +
                                ' sonuçtan ilk 30 gösteriliyor. Aramayı daraltın.',
                                style: const TextStyle(
                                  fontSize: 11, color: NohutBrand.muted)),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text('Takip listesinde bulamadınız mı?',
                            style: TextStyle(
                              color: _marketAccent(selectedStore),
                              fontSize: 12, fontWeight: FontWeight.w700)),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('finance-market-live-search'),
                          onPressed: onlineBusy ? null :
                            () => searchUntracked(changeDialog),
                          icon: onlineBusy
                            ? const SizedBox(
                                width: 15, height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2))
                            : const Icon(Icons.travel_explore, size: 18),
                          label: const Text('Kaynakta Ara'),
                        ),
                      ],
                    ),
                    if (onlineStatus.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(onlineStatus,
                          style: const TextStyle(
                            fontSize: 12, color: NohutBrand.muted)),
                      ),
                    if (sourceNeedsSetup && widget.onOpenMarketTracking != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey('finance-open-market-tracking'),
                          icon: const Icon(Icons.open_in_new),
                          onPressed: () {
                            Navigator.pop(dialogContext);
                            widget.onOpenMarketTracking!();
                          },
                          label: const Text('Market Fiyat Takibi’ne Git'),
                        ),
                      ),
                    for (final quote in activeOnline.take(20))
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: Row(
                            children: [
                              _marketBadge(selectedStore),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(quote.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                    Text(quote.depotName + ' · ' + quote.unit +
                                      ' · ' + formatTry(quote.priceCents) +
                                      (quote.discount == true
                                        ? ' · İndirim etiketi' : ''),
                                      style: const TextStyle(
                                        fontSize: 11, color: NohutBrand.muted)),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 7),
                              OutlinedButton(
                                key: ValueKey('finance-track-' + quote.key),
                                onPressed: () {
                                  final storeId = onlineStoreIds[quote.key];
                                  if (storeId == null) return;
                                  if (!byKey.containsKey(quote.key)) {
                                    final ok = widget.edit((db) =>
                                      addTrackedMarketQuote(db, quote,
                                        storeId: storeId));
                                    if (!ok) return;
                                  }
                                  byKey[quote.key] = {
                                    'key': quote.key,
                                    'title': quote.title,
                                    'market': quote.market,
                                    'depotName': quote.depotName,
                                    'unit': quote.unit,
                                    'priceCents': quote.priceCents,
                                  };
                                  changeDialog(() {
                                    selectQuote(quote.key);
                                    search.clear();
                                    onlineResults = <MarketQuote>[];
                                    onlineStoreIds = <String, String>{};
                                    onlineStatus = 'Ürün takibe eklendi '
                                      've alış formuna seçildi.';
                                  });
                                },
                                child: Text(byKey.containsKey(quote.key)
                                  ? 'Kullan' : 'Takip Et'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (activeOnline.length > 20)
                      Text('İlk 20 sonuç gösteriliyor. Aramayı daraltın.',
                        style: const TextStyle(
                          fontSize: 11, color: NohutBrand.muted)),
                    if (selectedStore == 'Diğer') ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: otherStore,
                        decoration: const InputDecoration(
                          labelText: 'Diğer marketin adı (isteğe bağlı)',
                          hintText: 'Örn. ŞOK, manav, toptancı')),
                    ],
                    if (market != null) ...[
                      const SizedBox(height: 7),
                      Text(
                        (market['market'] ?? '').toString() + ' · ' +
                        (market['depotName'] ?? '').toString() +
                        ' · Market fiyatı: ' +
                        (market['priceCents'] is int ?
                          formatTry(market['priceCents'] as int) : '—') +
                        ' / ' + (market['unit'] ?? '').toString(),
                        style: const TextStyle(
                          color: NohutBrand.muted, fontSize: 12)),
                    ],
                    const SizedBox(height: 12),
                    TextField(controller: date,
                      decoration: const InputDecoration(
                        labelText: 'Alım Tarihi (YYYY-MM-DD)')),
                    const SizedBox(height: 10),
                    TextField(controller: name,
                      decoration: const InputDecoration(
                        labelText: 'Ürün / Malzeme Adı')),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      key: ValueKey('purchase-unit-' + unit),
                      initialValue: unit,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Miktar Birimi'),
                      items: [
                        for (final u in financeUnits)
                          DropdownMenuItem(value: u, child: Text(u)),
                      ],
                      onChanged: (v) => changeDialog(() {
                        if (v == null || v == unit) return;
                        // Changing unit removes a stale price to prevent
                        // treating a kg price as a per-piece price.
                        unit = v;
                        price.clear();
                      }),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: quantity,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                      onChanged: (_) => changeDialog(() {}),
                      decoration: InputDecoration(
                        labelText: 'Kaç ' + unit + '? (ör. 2,5)')),
                    const SizedBox(height: 10),
                    TextField(
                      controller: price,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                      onChanged: (_) => changeDialog(() {}),
                      decoration: InputDecoration(
                        labelText: 'Gerçek alış fiyatı (₺ / ' + unit + ')',
                        helperText: 'Hatalı market fiyatını burada düzeltin. '
                          'Market Fiyat Takibi değişmez.')),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: method,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Ödeme'),
                      items: [
                        for (final value in financeMethods)
                          DropdownMenuItem(value: value, child: Text(value)),
                      ],
                      onChanged: (v) => changeDialog(() {
                        method = v ?? method;
                      }),
                    ),
                    const SizedBox(height: 10),
                    const SizedBox(height: 12),
                    const Text('İNDİRİM',
                      style: TextStyle(
                        color: NohutBrand.muted, fontSize: 12,
                        fontWeight: FontWeight.w800, letterSpacing: 0.5)),
                    const SizedBox(height: 7),
                    DropdownButtonFormField<String>(
                      key: ValueKey('finance-discount-type-$discountType'),
                      initialValue: discountType,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'İndirim Türü'),
                      items: const [
                        DropdownMenuItem(value: 'Yok',
                          child: Text('İndirim yok')),
                        DropdownMenuItem(value: 'Tutar',
                          child: Text('Tutar · ₺')),
                        DropdownMenuItem(value: 'Yüzde',
                          child: Text('Yüzde · %')),
                      ],
                      onChanged: (v) => changeDialog(() {
                        discountType = v ?? 'Yok';
                        discount.text = '0';
                      }),
                    ),
                    if (discountType != 'Yok') ...[
                      const SizedBox(height: 9),
                      TextField(
                        key: const ValueKey('finance-discount-value'),
                        controller: discount,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                        onChanged: (_) => changeDialog(() {}),
                        decoration: InputDecoration(
                          labelText: discountType == 'Tutar'
                            ? 'İndirim Tutarı (₺)' : 'İndirim Yüzdesi (%)',
                          helperText: 'Fişte gördüğünüz ek indirimi yazın.'),
                      ),
                    ],
                    const SizedBox(height: 5),
                    const Text(
                      'Kaynak fiyat zaten indirimliyse aynı indirimi '
                      'bir daha uygulamayın. Bu alan sadece alış kaydını '
                      'etkiler, Market Fiyat Takibi fiyatını değiştirmez.',
                      style: TextStyle(
                        fontSize: 11, color: NohutBrand.muted)),
                    TextField(controller: notes, maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Not (isteğe bağlı)')),
                    const SizedBox(height: 10),
                    if (subtotal != null && discountAmount != null)
                      Text('Ara toplam: ' + formatTry(subtotal) +
                        '   ·   İndirim: −' + formatTry(discountAmount),
                        style: const TextStyle(
                          color: NohutBrand.muted, fontSize: 12)),
                    Text('Ödenecek toplam: ' +
                        (total == null ? '—' : formatTry(total)),
                      key: const ValueKey('finance-material-net'),
                      style: const TextStyle(fontWeight: FontWeight.w800,
                        color: NohutBrand.green, fontSize: 19)),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(error!,
                          style: const TextStyle(color: Colors.red)),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Vazgeç')),
              FilledButton(
                key: const ValueKey('finance-material-save'),
                onPressed: () {
                  try {
                    final marketQuote = byKey[chosen];
                    final ok = widget.edit((state) => saveMaterialPurchase(
                      state,
                      id: existing?['id'] as int?,
                      date: date.text.trim(),
                      title: name.text.trim(),
                      unit: unit,
                      quantityMilli: _qty(quantity.text),
                      pricePerUnitCents: _price(price.text),
                      discountType: discountType,
                      discountValue: discountType == 'Yok' ? 0 :
                        _price(discount.text, allowZero: true),
                      marketKey: marketQuote == null ? '' : chosen,
                      storeBrand: selectedStore,
                      market: marketQuote == null
                        ? (selectedStore == 'Diğer'
                            ? (otherStore.text.trim().isEmpty
                                ? 'Diğer' : otherStore.text.trim())
                            : selectedStore)
                        : (marketQuote['market'] ?? '').toString() + ' · ' +
                          (marketQuote['depotName'] ?? '').toString(),
                      marketUnit: (marketQuote?['unit'] ?? '').toString(),
                      referencePriceCents: marketQuote?['priceCents'] as int?,
                      paymentMethod: method,
                      note: notes.text,
                    ));
                    if (ok) Navigator.pop(dialogContext);
                  } on FormatException catch (e) {
                    changeDialog(() => error = e.message);
                  }
                },
                child: const Text('Kaydet'),
              ),
            ],
          );
        },
      ),
    );
    dialogOpen = false;
    // Match the repo's existing dialog controller disposal timing.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    for (final c in [date, name, quantity, price, notes, search, otherStore, discount]) {
      c.dispose();
    }
  }

  Future<String?> _pickMaterialDay(String current, BuildContext ctx) async {
    final today = DateTime.parse(_today());
    final first = DateTime(2000);
    final parsed = DateTime.tryParse(current) ?? today;
    final initial = parsed.isAfter(today) ? today :
      (parsed.isBefore(first) ? first : parsed);
    final picked = await showDatePicker(
      context: ctx, initialDate: initial, firstDate: first, lastDate: today,
      helpText: 'Alış Tarihi Seçin',
    );
    return picked?.toIso8601String().substring(0, 10);
  }

  Future<void> _quickMaterialForm([Json? existing]) async {
    final pickedStore = existing == null
      ? await _chooseMaterialMarket() : materialPurchaseStore(existing);
    if (pickedStore == null || !mounted) return;
    var store = pickedStore;
    var selectedDay = (existing?['date'] ?? day).toString();
    if (selectedDay.compareTo(_today()) > 0) selectedDay = _today();
    var method = (existing?['paymentMethod'] ?? 'Nakit').toString();
    final market = TextEditingController(
      text: store == 'Diğer' ? (existing?['market'] ?? '').toString() : '');
    final note = TextEditingController(text: (existing?['note'] ?? '').toString());
    final amounts = <TextEditingController>[
      if (existing?['amountsCents'] is List)
        for (final value in existing!['amountsCents'] as List)
          if (value is int) TextEditingController(text: _tl(value)),
    ];
    if (amounts.isEmpty) amounts.add(TextEditingController());
    final removed = <TextEditingController>[];
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (context, redraw) {
        int? total;
        try {
          total = quickMaterialTotalCents(
            amounts.map((c) => parseExpenseCents(c.text)).toList());
        } on FormatException {
          // Incomplete input is not a zero-value expense.
        }
        return AlertDialog(
          title: Text(existing == null ?
            'Hızlı Gider Ekle' : 'Hızlı Gider Düzenle'),
          content: SizedBox(width: 490, child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Ürün ve miktar girmeden, aynı marketteki '
                  'alış tutarlarını kaydedin. Fişteki net tutarları girin.',
                  style: TextStyle(color: NohutBrand.muted)),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('finance-quick-date'),
                  onPressed: () async {
                    final value = await _pickMaterialDay(selectedDay, context);
                    if (value != null && context.mounted) {
                      redraw(() => selectedDay = value);
                    }
                  },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text('Alış tarihi: $selectedDay'),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final name in materialStores)
                    ChoiceChip(
                      label: Text(name), selected: name == store,
                      selectedColor: _marketAccent(name).withValues(alpha: 0.15),
                      labelStyle: TextStyle(color: _marketAccent(name),
                        fontWeight: FontWeight.w700),
                      onSelected: (_) => redraw(() => store = name),
                    ),
                ]),
                if (store == 'Diğer') ...[
                  const SizedBox(height: 10),
                  TextField(controller: market,
                    decoration: const InputDecoration(
                      labelText: 'Market / tedarikçi adı (isteğe bağlı)')),
                ],
                const SizedBox(height: 12),
                for (var i = 0; i < amounts.length; i++)
                  Padding(
                    key: ObjectKey(amounts[i]),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Expanded(child: TextField(
                        key: ValueKey('finance-quick-amount-$i'),
                        controller: amounts[i],
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Tutar ' + (i + 1).toString() + ' (₺)'),
                        onChanged: (_) => redraw(() => error = null),
                      )),
                      IconButton(
                        tooltip: 'Tutarı kaldır',
                        onPressed: amounts.length == 1 ? null : () =>
                          redraw(() => removed.add(amounts.removeAt(i))),
                        icon: const Icon(Icons.remove_circle_outline)),
                    ]),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('finance-quick-add-amount'),
                  onPressed: amounts.length >= 100 ? null : () =>
                    redraw(() => amounts.add(TextEditingController())),
                  icon: const Icon(Icons.add),
                  label: const Text('Tutar Ekle'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: method, isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Ödeme'),
                  items: [
                    for (final item in financeMethods)
                      DropdownMenuItem(value: item, child: Text(item)),
                  ],
                  onChanged: (value) => redraw(() => method = value ?? method),
                ),
                const SizedBox(height: 10),
                TextField(controller: note,
                  decoration: const InputDecoration(labelText: 'Not (isteğe bağlı)')),
                const SizedBox(height: 12),
                Text('Toplam: ' + (total == null ? '—' : formatTry(total)),
                  key: const ValueKey('finance-quick-total'),
                  style: const TextStyle(fontSize: 20,
                    fontWeight: FontWeight.w800, color: NohutBrand.green)),
                if (error != null)
                  Text(error!, style: const TextStyle(color: Colors.red)),
              ],
            ),
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Vazgeç')),
            FilledButton(
              key: const ValueKey('finance-quick-save'),
              onPressed: () {
                try {
                  final values = amounts.map((c) => parseExpenseCents(c.text)).toList();
                  quickMaterialTotalCents(values);
                  final ok = widget.edit((db) => saveQuickMaterialPurchase(
                    db, id: existing?['id'] as int?, date: selectedDay,
                    storeBrand: store, amountsCents: values,
                    market: market.text, paymentMethod: method, note: note.text));
                  if (ok) Navigator.pop(ctx, true);
                } on FormatException catch (e) {
                  redraw(() => error = e.message);
                }
              },
              child: const Text('Kaydet')),
          ],
        );
      }),
    );
    if (saved == true && mounted) {
      setState(() {
        day = selectedDay;
        month = selectedDay.substring(0, 7);
      });
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
    for (final c in [...amounts, ...removed, market, note]) {
      c.dispose();
    }
  }

  Future<void> _voidMaterial(Json item) async {
    final answer = await askFields(context, 'Malzeme İptal',
      [('İptal nedeni', '')], validate: (v) =>
        v[0].trim().isEmpty ? 'İptal nedeni gerekli' : null);
    if (answer == null) return;
    widget.edit((s) =>
      voidMaterialPurchase(s, item['id'] as int, answer.first));
  }

  Widget _materials() {
    final list = financeRows(widget.state, 'materials')
      .where((p) => p['date'] == day)
      .toList()..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
    final sum = list.where((p) => p['voided'] != true)
      .fold<int>(0, (v, p) => v + (p['totalCents'] as int));
    String detail(Json p) => (isQuickMaterial(p)
        ? (p['amountsCents'] as List).whereType<int>()
            .map(formatTry).join(' + ') + ' · Hızlı kayıt'
        : _quantity(p['quantityMilli'] as int) + ' ' +
          p['unit'].toString() + ' × ' +
          formatTry(p['pricePerUnitCents'] as int) +
          ((p['discountCents'] ?? 0) is int &&
            (p['discountCents'] ?? 0) > 0
            ? ' · İndirim: −' + formatTry(p['discountCents'] as int) : '')) +
        (p['market'] == '' || p['market'] == null ? '' : ' · ' + p['market'].toString());
    return LedgerSheet(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // §24.8: new daily purchases use only the quick form. Itemized
        // (product) records from before stay readable and editable below.
        _heading('Günlük Malzeme Alımı', kicker: 'Günlük defter',
          action: FilledButton.icon(
            key: const ValueKey('finance-new-quick-material'),
            onPressed: () => _quickMaterialForm(),
            icon: const Icon(Icons.add),
            label: const Text('Hızlı Gider Ekle'))),
        Row(
          children: [
            LedgerStepper(
              label: day, size: 19,
              labelKey: const ValueKey('finance-material-day-picker'),
              prevTip: 'Önceki gün', nextTip: 'Sonraki gün',
              onPrev: () => _shiftDay(-1), onNext: () => _shiftDay(1),
              onLabel: () async {
                final picked = await _pickMaterialDay(day, context);
                if (picked != null && mounted) setState(() {
                  day = picked;
                  month = picked.substring(0, 7);
                });
              },
            ),
            const Spacer(),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              const Text('GÜNLÜK TOPLAM', style: Ledger.caps),
              const SizedBox(height: 4),
              Text(formatTry(sum), style: Ledger.figure(24)),
            ]),
          ],
        ),
        const SizedBox(height: 14),
        LedgerTable(
          columns: const [
            LedgerColumn('Market', width: 96),
            LedgerColumn('Kalem', flex: 5),
            LedgerColumn('Ödeme', flex: 1),
            LedgerColumn('Tutar', flex: 2, end: true),
            LedgerColumn('', width: 48, end: true),
          ],
          empty: 'Bu gün malzeme alımı kaydedilmedi.',
          rows: [
            for (final p in list) [
              _marketBadge(materialPurchaseStore(p)),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ledgerCell((p['title'] ?? '').toString() +
                  (p['voided'] == true ? ' · İPTAL' : ''), strong: true,
                  color: p['voided'] == true ? Ledger.muted : null),
                const SizedBox(height: 2),
                Text(detail(p), style: Ledger.small),
              ]),
              ledgerCell((p['paymentMethod'] ?? '').toString()),
              Text(formatTry(p['totalCents'] as int), style: Ledger.figure(15,
                color: p['voided'] == true ? Ledger.muted : Ledger.ink).copyWith(
                decoration: p['voided'] == true ? TextDecoration.lineThrough : null)),
              if (p['voided'] != true)
                PopupMenuButton<String>(
                  tooltip: 'Malzeme işlemleri',
                  onSelected: (action) =>
                    action == 'edit'
                      ? (isQuickMaterial(p) ? _quickMaterialForm(p) : _materialForm(p))
                      : _voidMaterial(p),
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'edit', child: Text('Düzenle')),
                    PopupMenuItem(value: 'void', child: Text('İptal Et')),
                  ],
                )
              else const SizedBox.shrink(),
            ],
          ],
        ),
      ],
    ));
  }

  Future<void> _payrollForm([Json? current]) async {
    final people = asMaps(widget.state['employees']);
    if (people.isEmpty) {
      _error('Ayarlar › Personel üzerinden çalışan ekleyin.');
      return;
    }
    int selected = current?['employeeId'] is int ?
      current!['employeeId'] as int : people.first['id'] as int;
    final hours = TextEditingController(text: current == null ?
      '0' : _try((current['workedMinutes'] as int) / 60));
    final bonus = TextEditingController(text: current == null ?
      '0' : _tl(current['bonusCents'] as int));
    final advance = TextEditingController(text: current == null ?
      '0' : _tl(current['advanceCents'] as int));
    bool paid = current?['paid'] == true;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, changeDialog) {
          final employee = people.where((p) => p['id'] == selected).first;
          final payType = (employee['payType'] ?? '').toString();
          final rate = employee['payRateCents'];
          final configured = rate is int && rate > 0 &&
            ['Saatlik', 'Haftalık Sabit'].contains(payType);
          final hourly = payType == 'Saatlik';
          return AlertDialog(
            title: Text('Haftalık Maaş · ' + week),
            content: SizedBox(
              width: 470,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DropdownButtonFormField<int>(
                      initialValue: selected,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Personel (Ayarlar bağlantısı)'),
                      items: [
                        for (final p in people)
                          DropdownMenuItem(
                            value: p['id'] as int,
                            child: Text((p['name'] ?? '').toString())),
                      ],
                      onChanged: current != null ? null : (v) =>
                        changeDialog(() => selected = v ?? selected),
                    ),
                    const SizedBox(height: 12),
                    Text(configured ?
                      payType + ' · ' + formatTry(rate) :
                      'Önce Ayarlar › Personel › Düzenle: Ücret girin.',
                      style: TextStyle(
                        color: configured ? NohutBrand.green : Colors.red,
                        fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    if (hourly) ...[
                      TextField(controller: hours,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Haftalık çalışma saati')),
                      const SizedBox(height: 10),
                    ],
                    TextField(controller: bonus,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Prim / Ek ödeme (₺)')),
                    const SizedBox(height: 10),
                    TextField(controller: advance,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Önceden verilen avans (₺)',
                        helperText: 'Avans giderden tekrar düşülmez; '
                          'yalnızca kalan ödeme tutarını azaltır.')),
                    const SizedBox(height: 10),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: paid,
                      title: const Text('Maaş ödendi'),
                      subtitle: const Text(
                        'Yalnızca kayıt; banka/kasadan para çekmez.'),
                      onChanged: current?['paid'] == true ? null : (v) =>
                        changeDialog(() => paid = v ?? false),
                    ),
                    if (error != null)
                      Text(error!, style: const TextStyle(color: Colors.red)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Vazgeç')),
              FilledButton(
                key: const ValueKey('finance-payroll-save'),
                onPressed: !configured ? null : () {
                  try {
                    final minutes = hourly ?
                      (_decimal(hours.text, allowZero: true) * 60).round() : 0;
                    final ok = widget.edit((state) => saveWeeklyPayroll(state,
                      employeeId: selected,
                      weekStart: week,
                      workedMinutes: minutes,
                      bonusCents: _price(bonus.text, allowZero: true),
                      advanceCents: _price(advance.text, allowZero: true),
                      paid: paid));
                    if (ok) Navigator.pop(dialogContext);
                  } on FormatException catch (e) {
                    changeDialog(() => error = e.message);
                  }
                },
                child: const Text('Kaydet'),
              ),
            ],
          );
        },
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    hours.dispose(); bonus.dispose(); advance.dispose();
  }

  /// Payroll ledger (same math as the phones: payrollWeek): earned, paid,
  /// remaining and status per person for the selected week.
  static Color _payStatusColor(String status) => switch (status) {
    'Ödendi' => Ledger.credit,
    'Kısmen Ödendi' => Ledger.amber,
    'Ödenmedi' => Ledger.debit,
    _ => Ledger.muted,
  };

  Widget _ledger(List<Json> rows) {
    if (rows.isEmpty) return const SizedBox.shrink();
    String money(Object? c) => c is int ? formatTry(c) : '—';
    return LedgerTable(
      key: const ValueKey('payroll-ledger'),
      columns: const [
        LedgerColumn('Maaş Defteri · Personel', flex: 3),
        LedgerColumn('Saat', flex: 1, end: true),
        LedgerColumn('Kazanılan', flex: 2, end: true),
        LedgerColumn('Ödenen', flex: 2, end: true),
        LedgerColumn('Kalan', flex: 2, end: true),
        LedgerColumn('Durum', flex: 2),
      ],
      rows: [
        for (final r in rows) [
          Row(children: [StaffFace('${r['name']}', size: 26), Expanded(child: ledgerCell('${r['name']}', strong: true))]),
          ledgerCell(r['minutes'] is int && (r['minutes'] as int) > 0
            ? _quantity((r['minutes'] as int) * 1000 ~/ 60) + ' sa' : '—',
            figure: true),
          ledgerCell(money(r['earnedCents']), figure: true),
          ledgerCell(money(r['paidCents']), figure: true),
          ledgerCell(money(r['remainingCents']), figure: true,
            color: (r['remainingCents'] is int && (r['remainingCents'] as int) > 0)
              ? Ledger.debit : null),
          LedgerStatus('${r['financialStatus']}',
            _payStatusColor('${r['financialStatus']}')),
        ],
      ],
    );
  }

  Widget _payroll() {
    final list = financeRows(widget.state, 'weeklyPayroll')
      .where((p) => p['weekStart'] == week)
      .toList();
    final rows = payrollWeek(widget.state, week, today: istanbulDayOfInstant(DateTime.now()));
    final ledgerEarned = rows
      .where((r) => r['legacy'] != true && r['earnedCents'] is int)
      .fold<int>(0, (v, r) => v + (r['earnedCents'] as int));
    final total = list.fold<int>(0, (v, p) => v + (p['grossCents'] as int)) + ledgerEarned;
    final paid = rows.fold<int>(0, (v, r) =>
      v + (r['paidCents'] is int ? r['paidCents'] as int : 0));
    final remaining = rows.fold<int>(0, (v, r) =>
      v + (r['remainingCents'] is int ? r['remainingCents'] as int : 0));
    final unknown = rows.where((r) => r['financialStatus'] == 'Ücret belirlenmedi').length;
    final end = weekEndOf(week);
    return LedgerSheet(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('Haftalık Personel Maaşları', kicker: 'Haftalık defter',
          action: FilledButton.icon(
            key: const ValueKey('finance-new-payroll'),
            onPressed: () => _payrollForm(),
            icon: const Icon(Icons.add),
            label: const Text('Haftalık Maaş Ekle'))),
        Row(children: [
          LedgerStepper(label: week + ' – ' + end, size: 19,
            prevTip: 'Önceki hafta', nextTip: 'Sonraki hafta',
            onPrev: () => _shiftWeek(-1), onNext: () => _shiftWeek(1)),
        ]),
        const SizedBox(height: 16),
        LedgerFigures([
          LedgerFigure('Haftalık hak ediş', formatTry(total),
            foot: unknown > 0 ? '$unknown kişide ücret belirlenmedi' : null),
          LedgerFigure('Ödenen', formatTry(paid), color: Ledger.credit),
          LedgerFigure('Kalan', formatTry(remaining),
            color: remaining > 0 ? Ledger.debit : Ledger.ink),
        ]),
        const SizedBox(height: 22),
        _ledger(rows),
        if (list.isEmpty && rows.isEmpty)
          LedgerTable(columns: const [LedgerColumn('Maaş Defteri')], rows: const [],
            empty: 'Bu hafta için maaş kaydı yok.'),
        if (list.isNotEmpty) ...[
          const SizedBox(height: 22),
          const Text('ELLE GİRİLEN HAFTALIK KAYITLAR', style: Ledger.caps),
          const SizedBox(height: 4),
        ],
        for (final p in list)
          LedgerLine(
            leading: StaffFace('${p['employeeName'] ?? ''}', size: 30, gap: 0),
            label: (p['employeeName'] ?? '').toString(),
            note: (p['payType'] ?? '').toString() +
              ' · ' + formatTry(p['rateCents'] as int) +
              (p['payType'] == 'Saatlik' ?
                ' × ' + _quantity((p['workedMinutes'] as int) * 1000 ~/ 60) +
                  ' saat' : '') +
              ' · Prim: ' + formatTry(p['bonusCents'] as int) +
              ' · Avans: ' + formatTry(p['advanceCents'] as int) +
              ' · Kalan ödeme: ' + formatTry(p['payableCents'] as int) +
              (p['paid'] == true ? ' · Ödendi' : ' · Ödenmedi'),
            amount: formatTry(p['grossCents'] as int),
            trailing: p['paid'] == true ? const SizedBox(width: 40) :
              PopupMenuButton<String>(
                tooltip: 'Maaş işlemleri',
                onSelected: (action) {
                  if (action == 'edit') {
                    _payrollForm(p);
                  } else {
                    widget.edit((s) => markWeeklyPayrollPaid(
                      s, p['employeeId'] as int, week));
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'edit', child: Text('Düzenle')),
                  PopupMenuItem(value: 'paid',
                    child: Text('Ödendi Olarak İşaretle')),
                ],
              ),
          ),
        const SizedBox(height: 18),
        _notice('Maaş oranları Ayarlar › Personel kaydından gelir. '
          'Saatler otomatik tahmin edilmez. Haftalık gider, '
          'haftanın bittiği ayda bir kez sayılır. SGK ayrı aylık giderdir.'),
      ],
    ));
  }

  Future<void> _fixedForm([Json? old]) async {
    final answers = await askFields(context,
      old == null ? 'Aylık Sabit Gider Ekle' : 'Sabit Gider Düzenle',
      [
        ('Kategori', (old?['category'] ?? 'Kira').toString()),
        ('Gider Adı', (old?['name'] ?? '').toString()),
        ('Aylık Tutar (₺)', old == null ? '' :
          _tl(old['amountCents'] as int)),
        ('Başlangıç Ayı (YYYY-MM)',
          (old?['startMonth'] ?? month).toString()),
        ('Ödeme Günü (1–28)', (old?['dueDay'] ?? 1).toString()),
        ('Aktif', old?['active'] == false ? 'Hayır' : 'Evet'),
      ],
      choices: {
        0: financeFixedCategories,
        5: ['Evet', 'Hayır'],
      },
      validate: (values) {
        if (values[1].trim().isEmpty ||
            !validFinanceMonth(values[3]) ||
            (int.tryParse(values[4]) ?? 0) < 1 ||
            (int.tryParse(values[4]) ?? 29) > 28) {
          return 'Ad, ay veya ödeme günü geçersiz.';
        }
        try { _price(values[2]); } on FormatException catch (e) {
          return e.message;
        }
        return null;
      },
    );
    if (answers == null) return;
    widget.edit((state) => saveMonthlyFixed(state,
      id: old?['id'] as int?,
      category: answers[0],
      name: answers[1],
      amountCents: _price(answers[2]),
      startMonth: answers[3],
      dueDay: int.parse(answers[4]),
      active: answers[5] == 'Evet',
    ));
  }

  Widget _fixed() {
    final fixed = financeRows(widget.state, 'monthlyFixed');
    final payments = financeRows(widget.state, 'fixedPayments');
    final dueRows = fixedDueRows(widget.state, month);
    final dueIds = {for (final (f, _) in dueRows) f['id']};
    final amountFor = {for (final (f, a) in dueRows) f['id']: a};
    final total = dueRows.fold<int>(0, (v, r) => v + r.$2);
    bool isPaid(Map f) => payments.any((r) =>
        r['templateId'] == f['id'] && r['month'] == month);
    final paidTotal = dueRows.where((r) => isPaid(r.$1))
        .fold<int>(0, (v, r) => v + r.$2);
    final today = istanbulDay(DateTime.now().toUtc());
    return LedgerSheet(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('Aylık Sabit Giderler', kicker: 'Tahakkuk · ' + financeMonthLabel(month),
          action: FilledButton.icon(
            onPressed: () => _fixedForm(),
            icon: const Icon(Icons.add),
            label: const Text('Sabit Gider Ekle'))),
        LedgerFigures([
          LedgerFigure('Bu ay tahakkuk eden', formatTry(total)),
          LedgerFigure('Ödenen', formatTry(paidTotal), color: Ledger.credit),
          LedgerFigure('Kalan', formatTry(total - paidTotal),
            color: total > paidTotal ? Ledger.debit : Ledger.ink,
            emphasis: total > paidTotal),
        ]),
        const SizedBox(height: 22),
        LedgerTable(
          columns: const [
            LedgerColumn('Gider', flex: 5),
            LedgerColumn('Ödeme günü', flex: 2),
            LedgerColumn('Tutar', flex: 2, end: true),
            LedgerColumn('Durum', flex: 2),
            LedgerColumn('', flex: 3, end: true),
          ],
          empty: 'Henüz sabit gider tanımlanmadı.',
          rows: [
            for (final f in fixed) (() {
              final due = dueIds.contains(f['id']);
              final paid = isPaid(f);
              final late = due && !paid && (month.compareTo(today.substring(0, 7)) < 0 ||
                  (month == today.substring(0, 7) &&
                    int.parse(today.substring(8)) > (f['dueDay'] as int? ?? 1)));
              final (label, color) = !due
                  ? (f['active'] == false ? 'Pasif' : 'Bu ay yok', Ledger.muted)
                  : paid ? ('Ödendi', Ledger.credit)
                  : late ? ('Gecikti', Ledger.debit)
                  : ('Bekliyor', Ledger.amber);
              return <Widget>[
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ledgerCell((f['name'] ?? '').toString(), strong: true),
                  const SizedBox(height: 2),
                  Text('${f['category']} · Başlangıç: '
                    '${financeMonthLabel('${f['startMonth']}')}', style: Ledger.small),
                ]),
                ledgerCell('Her ayın ${f['dueDay']}. günü'),
                ledgerCell(formatTry(amountFor[f['id']] ?? f['amountCents'] as int),
                  figure: true, color: due ? null : Ledger.muted),
                LedgerStatus(label, color),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (due)
                    Flexible(child: TextButton(
                      onPressed: () => widget.edit((s) =>
                        markMonthlyFixedPaid(s, f['id'] as int, month, !paid)),
                      child: Text(paid ? 'Geri Al' : 'Ödendi İşaretle',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    )),
                  IconButton(
                    tooltip: 'Sabit gider düzenle',
                    onPressed: () => _fixedForm(f),
                    icon: const Icon(Icons.edit_outlined, size: 19)),
                ]),
              ];
            })(),
          ],
        ),
        const SizedBox(height: 18),
        _notice('Kira, SGK, Muhasebe gibi aylık tutarlar otomatik '
          'tahakkuk eder. Tutar değişikliği bu aydan itibaren geçerlidir; '
          'pasif yapılan gider geçmiş aylardan silinmez. Ödendi işareti '
          'sadece takip içindir; kasa bakiyesine işlem göndermez.'),
      ],
    ));
  }

  Future<void> _otherForm() async {
    final answers = await askFields(context, 'Diğer Gider Ekle', [
      ('Kategori', 'Yol / Nakliye'),
      ('Gider Adı', ''),
      ('Tarih (YYYY-MM-DD)', day),
      ('Tutar (₺)', ''),
      ('Ödeme', 'Nakit'),
    ],
      choices: {0: financeOtherCategories, 4: financeMethods},
      validate: (v) {
        if (v[1].trim().isEmpty || !validBusinessDate(v[2])) {
          return 'Ad veya tarih geçersiz.';
        }
        try { _price(v[3]); } on FormatException catch (e) {
          return e.message;
        }
        return null;
      },
    );
    if (answers == null) return;
    widget.edit((s) => saveOtherExpense(s,
      category: answers[0], name: answers[1], day: answers[2],
      amountCents: _price(answers[3]), paymentMethod: answers[4]));
  }

  Widget _other() {
    final items = financeRows(widget.state, 'other')
      .where((r) => (r['date'] as String? ?? '').startsWith(month))
      .toList()..sort((a, b) =>
        (b['date'] as String).compareTo(a['date'] as String));
    final sum = items.where((p) => p['voided'] != true)
      .fold<int>(0, (v, p) => v + (p['amountCents'] as int));
    const columns = [
      LedgerColumn('Tarih', flex: 2),
      LedgerColumn('Gider', flex: 5),
      LedgerColumn('Kategori', flex: 3),
      LedgerColumn('Ödeme', flex: 2),
      LedgerColumn('Tutar', flex: 2, end: true),
      LedgerColumn('', width: 48, end: true),
    ];
    return LedgerSheet(child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('Diğer Günlük Giderler', kicker: financeMonthLabel(month),
          action: FilledButton.icon(
            onPressed: _otherForm, icon: const Icon(Icons.add),
            label: const Text('Gider Ekle'))),
        LedgerTable(
          columns: columns,
          empty: 'Bu ay diğer gider kaydı yok.',
          rows: [
            for (final p in items) [
              ledgerCell(p['date'].toString(), figure: true),
              ledgerCell(p['name'].toString() +
                (p['voided'] == true ? ' · İPTAL' : ''), strong: true,
                color: p['voided'] == true ? Ledger.muted : null),
              ledgerCell(p['category'].toString()),
              ledgerCell(p['paymentMethod'].toString()),
              Text(formatTry(p['amountCents'] as int), style: Ledger.figure(15,
                color: p['voided'] == true ? Ledger.muted : Ledger.ink).copyWith(
                decoration: p['voided'] == true ? TextDecoration.lineThrough : null)),
              if (p['voided'] != true)
                IconButton(
                  icon: const Icon(Icons.cancel_outlined, size: 19),
                  tooltip: 'Gider iptal et',
                  onPressed: () async {
                    final answer = await askFields(context, 'Gider İptal',
                      [('İptal nedeni', '')],
                      validate: (v) => v.first.isEmpty ?
                        'İptal nedeni gerekli' : null);
                    if (answer != null) {
                      widget.edit((s) => voidOtherExpense(
                        s, p['id'] as int, answer.first));
                    }
                  },
                )
              else const SizedBox.shrink(),
            ],
          ],
          total: items.isEmpty ? null : [
            const SizedBox.shrink(),
            ledgerCell('Ay toplamı', strong: true),
            const SizedBox.shrink(), const SizedBox.shrink(),
            Text(formatTry(sum), style: Ledger.figure(16.5)),
            const SizedBox.shrink(),
          ],
        ),
      ],
    ));
  }

  Future<void> _manualPlatformForm(String source) async {
    if (platformHasAutomaticSales(widget.state, source, month)) {
      _error('Otomatik satışlar bulundu. Manuel toplam eklenemez.');
      return;
    }
    final current = manualPlatformIncome(widget.state, source, month);
    final values = await askFields(
      context, source + ' · Manuel Gelir (' + month + ')', [
        ('Tutar Türü', (current?['kind'] ?? 'Brüt').toString()),
        ('Tutar (₺)', current == null ? '' :
          _tl(current['amountCents'] as int)),
        ('Not / Ekstre Kaynağı', (current?['note'] ?? '').toString()),
      ],
      choices: {0: manualIncomeTypes},
      validate: (v) {
        if (v.length < 3 || !manualIncomeTypes.contains(v[0])) {
          return 'Brüt veya Net seçin.';
        }
        try {
          _price(v[1]);
        } on FormatException catch (e) {
          return e.message;
        }
        return null;
      },
    );
    if (values == null || !mounted) return;
    try {
      widget.edit((db) => saveManualPlatformIncome(db,
        source: source, month: month, kind: values[0],
        amountCents: _price(values[1]), note: values[2]));
    } on FormatException catch (e) {
      _error(e.message);
    }
  }

  Future<void> _deleteManualPlatform(String source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Manuel gelir kaydını iptal et'),
        content: Text(source + ' · ' + month +
          '\nBu manuel toplam finans hesabından çıkarılacak.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Vazgeç')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Kaydı İptal Et')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      widget.edit((db) => voidManualPlatformIncome(db, source, month));
    } on FormatException catch (e) {
      _error(e.message);
    }
  }

  Widget _platformLine(FinancePlatformFigure p) {
    String money(int? c) => c == null ? '—' : formatTry(c);
    final manualStored = p.isAutomatic &&
        manualPlatformIncome(widget.state, p.source, month) != null;
    if (p.isAutomatic) {
      return LedgerLine(
        indent: 14,
        label: p.source,
        note: 'Otomatik · ' + p.automaticOrders.toString() +
          ' teslim edilmiş sipariş · Brüt ' + money(p.grossCents) +
          ' · Kesinti ' + (p.deductionCents == null
            ? 'oranı bilinmiyor' : money(p.deductionCents)) +
          (manualStored ? '\nManuel toplam saklanır ama otomatik satış varken '
            'hesaba katılmaz (çifte sayım önleme).' : ''),
        amount: money(p.netCents),
        amountColor: p.netCents == null ? Ledger.muted : null,
      );
    }
    if (p.isManual) {
      return LedgerLine(
        indent: 14,
        label: p.source,
        note: 'Manuel ' + (p.inputKind ?? '') + ' · ' + month +
          ' · Brüt ' + money(p.grossCents) +
          ' · Kesinti ' + money(p.deductionCents) +
          (p.netCents == null ? ' · Komisyon oranı eksik' : ''),
        amount: money(p.netCents),
        amountColor: p.netCents == null ? Ledger.muted : null,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          TextButton(
            key: ValueKey('finance-manual-platform-' + p.source),
            onPressed: () => _manualPlatformForm(p.source),
            child: const Text('Düzenle')),
          TextButton(
            onPressed: () => _deleteManualPlatform(p.source),
            child: const Text('İptal Et')),
        ]),
      );
    }
    final manualAllowed = manualIncomePlatforms.contains(p.source);
    return LedgerLine(
      indent: 14,
      label: p.source,
      note: manualAllowed
        ? 'Otomatik kayıt yok · Manuel giriş yapılabilir'
        : 'Bu ay teslim edilmiş sipariş yok',
      amount: manualAllowed ? '—' : formatTry(0),
      amountColor: Ledger.muted,
      trailing: manualAllowed ? TextButton.icon(
        key: ValueKey('finance-manual-platform-' + p.source),
        onPressed: () => _manualPlatformForm(p.source),
        icon: const Icon(Icons.add, size: 17),
        label: const Text('Manuel Gelir Gir')) : null,
    );
  }

  Widget _group(String text) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 2),
    child: Text(text.toUpperCase(), style: Ledger.caps),
  );

  Widget _overview() {
    final report = financeMonthSummary(widget.state, month);
    final platforms = financePlatformFigures(widget.state, month);
    final total = report.totalExpensesCents;
    final estimate = report.estimateCents;
    final breakdown = <(String, int)>[
      ('Günlük Malzeme', report.materialsCents),
      ('Haftalık Maaşlar', report.payrollCents),
      ('Aylık Sabit Giderler', report.fixedCents),
      ('Diğer Giderler', report.otherCents),
    ];
    final estimateColor = estimate == null ? Ledger.muted
      : estimate < 0 ? Ledger.debit : Ledger.credit;
    final figures = LedgerSheet(child: LedgerFigures([
      LedgerFigure('Yerel Tahsilat (Masa / Gel-Al)',
        formatTry(report.localReceiptsCents), foot: 'Gerçek ödemeler'),
      LedgerFigure('Online Tahmini Net', formatTry(report.onlineKnownNetCents),
        foot: report.missingOnlineRate
          ? formatTry(report.onlineUnpricedGrossCents) + ' brüt oransız'
          : 'Platform kesintisi sonrası'),
      LedgerFigure('Toplam Gider', formatTry(total), color: Ledger.debit,
        foot: 'Malzeme · maaş · sabit · diğer'),
      LedgerFigure('Tahmini Faaliyet Farkı',
        estimate == null ? '—' : formatTry(estimate),
        color: estimateColor, emphasis: true,
        foot: estimate == null ? 'Komisyon oranı eksik' : 'Yasal kâr değildir'),
    ]));
    final statement = LedgerSheet(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading('Aylık Gelir · Gider',
            kicker: 'Gelir tablosu · ' + financeMonthLabel(month)),
          _group('Gelir'),
          LedgerLine(indent: 14, label: 'Yerel tahsilat',
            note: 'Masa / Gel-Al · alınan ödemeler',
            amount: formatTry(report.localReceiptsCents)),
          for (final p in platforms) _platformLine(p),
          LedgerLine(label: 'Bilinen gelir', strong: true, rule: false,
            amount: formatTry(report.knownIncomeCents)),
          const SizedBox(height: 14),
          _group('Gider'),
          for (final item in breakdown)
            LedgerLine(indent: 14, label: item.$1,
              share: total > 0 ? item.$2 / total : 0,
              amount: formatTry(item.$2)),
          LedgerLine(label: 'Toplam gider', strong: true, rule: false,
            amount: formatTry(total), amountColor: Ledger.debit),
          const SizedBox(height: 8),
          const LedgerDoubleRule(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(children: [
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tahmini Faaliyet Farkı', style: Ledger.title(19)),
                  const SizedBox(height: 2),
                  Text(estimate == null
                    ? 'Bazı online siparişlerin oranı bilinmediği için hesaplanmadı'
                    : 'Bilinen gelir − toplam gider', style: Ledger.small),
                ],
              )),
              Text(estimate == null ? '—' : formatTry(estimate),
                style: Ledger.figure(28, color: estimateColor)),
            ]),
          ),
        ],
      ),
    );
    final notes = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('NOTLAR', style: Ledger.caps),
        const SizedBox(height: 12),
        if (widget.onlineWarning != null) ...[
          _notice(widget.onlineWarning!, color: Ledger.amber,
            title: 'Online veri'),
          const SizedBox(height: 16),
        ],
        if (report.missingOnlineRate) ...[
          _notice('Bazı online siparişlerin komisyon oranı bilinmiyor: ' +
            formatTry(report.onlineUnpricedGrossCents) +
            ' brüt. Tahmini faaliyet farkı bilinçli olarak gizlendi. '
            'Raporlar › Genel Bakış üzerinden oranları girin.',
            color: Ledger.debit, title: 'Komisyon oranı eksik'),
          const SizedBox(height: 16),
        ],
        _notice('Otomatik veri gelmiyorsa Yemeksepeti ve Migros Yemek için '
          'aylık toplamı ilgili satırdan manuel girin. Brüt mü Net mi seçin. '
          'Net tutardan ikinci kez komisyon düşülmez; Brüt tutar için kayıtlı '
          'kesinti oranı kullanılır. Manuel giriş yalnızca Finans raporuna '
          'eklenir; sipariş oluşturmaz ve kasa/banka bakiyesini değiştirmez.',
          title: 'Manuel platform geliri'),
        const SizedBox(height: 16),
        _notice('Yönetim amaçlı yaklaşık hesap: yerel gerçek tahsilat + '
          'kaydedilmiş online siparişlerin tahmini neti − kaydedilen '
          'malzeme alımları, haftalık maaş tahakkuku ve sabit giderler. '
          'Stok tüketimi, vergi, gerçek banka mutabakatı ve eksik '
          'entegrasyonlar hesaplanmadı; yasal kâr değildir.',
          title: 'Hesap yöntemi'),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        figures,
        const SizedBox(height: 18),
        LayoutBuilder(builder: (context, box) => box.maxWidth >= 980
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 7, child: statement),
              const SizedBox(width: 28),
              Expanded(flex: 3, child: Padding(
                padding: const EdgeInsets.only(top: 6), child: notes)),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              statement, const SizedBox(height: 18), notes,
            ])),
      ],
    );
  }

  static const _tabs = [
    'Genel Bakış', 'Günlük Malzeme',
    'Haftalık Maaşlar', 'Sabit Giderler', 'Diğer Giderler',
  ];

  @override
  Widget build(BuildContext context) {
    final thisMonth = istanbulDay(DateTime.now().toUtc()).substring(0, 7);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Text('FİNANS DEFTERİ · GÜNLÜK ALIMLAR · HAFTALIK '
                    'MAAŞLAR · AYLIK GİDERLER', style: Ledger.caps,
                    maxLines: 1, overflow: TextOverflow.ellipsis)),
                const SizedBox(height: 2),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  LedgerStepper(label: financeMonthLabel(month), size: 30,
                    prevTip: 'Önceki ay', nextTip: 'Sonraki ay',
                    onPrev: () => _shiftMonth(-1), onNext: () => _shiftMonth(1)),
                  if (month != thisMonth)
                    TextButton(
                      onPressed: () => setState(() {
                        final today = istanbulDay(DateTime.now().toUtc());
                        month = today.substring(0, 7);
                        day = today;
                      }),
                      child: const Text('Bu Ay'),
                    ),
                ]),
              ],
            )),
            const SizedBox(width: 12),
            FilledButton.icon(
              key: const ValueKey('finance-pdf-export'),
              onPressed: _pdfBusy ? null : _exportPdfReport,
              icon: _pdfBusy
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(
                      color: Colors.white, strokeWidth: 2))
                : const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('PDF Raporu İndir'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LedgerTabs(tabs: _tabs, selected: tab, keyPrefix: 'finance-tab-',
          onSelect: (name) => setState(() => tab = name)),
        const SizedBox(height: 20),
        if (tab == 'Genel Bakış') _overview(),
        if (tab == 'Günlük Malzeme') _materials(),
        if (tab == 'Haftalık Maaşlar') _payroll(),
        if (tab == 'Sabit Giderler') _fixed(),
        if (tab == 'Diğer Giderler') _other(),
      ],
    );
  }
}
