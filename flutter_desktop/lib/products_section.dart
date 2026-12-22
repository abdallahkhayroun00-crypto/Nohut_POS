/// "Ürünler & Stok" (owner 2026-12-22): what sells on every channel, what
/// does not, which platform name is which product, and the stock.
library;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'notice.dart';
import 'operations_ui.dart' show EditState;
import 'order_reporting.dart' show istanbulDay;
import 'pos_logic.dart';
import 'product_links.dart';
import 'stock.dart';

class ProductsSection extends StatefulWidget {
  const ProductsSection({super.key, required this.state, required this.edit, this.now, this.initialTab = 'En Çok Satan'});
  final Json state;
  final EditState edit;
  final DateTime? now;
  final String initialTab;
  @override
  State<ProductsSection> createState() => _ProductsSectionState();
}

const _periods = ['Bugün', '7 gün', '30 gün', 'Bu ay', 'Tümü'];

class _ProductsSectionState extends State<ProductsSection> {
  late String tab = widget.initialTab;
  String period = '30 gün', query = '';
  String? channel;
  bool byMoney = false, onlyOpen = true;

  DateTime get _now => widget.now ?? DateTime.now();
  String get _today => istanbulDay(_now);
  String? get _from => switch (period) {
    'Bugün' => _today,
    '7 gün' => istanbulDay(_now.subtract(const Duration(days: 6))),
    '30 gün' => istanbulDay(_now.subtract(const Duration(days: 29))),
    'Bu ay' => '${_today.substring(0, 7)}-01',
    _ => null,
  };

  static const _short = {'Trendyol Go': 'Trendyol', 'Migros Yemek': 'Migros'};
  static String _ch(String c) => _short[c] ?? c;
  static String _day(DateTime? at) => at == null ? 'hiç satılmadı' : istanbulDay(at).split('-').reversed.join('.');

  Widget _sheet(List<Widget> children, {Widget? head}) => LedgerSheet(child: Material(type: MaterialType.transparency,
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [?head, ...children])));

  List<(String, List<Widget>)> _filters({bool channels = true}) => [
    ('Dönem', [for (final p in _periods) NohutChip(key: ValueKey('period-$p'), label: p, selected: period == p, onTap: () => setState(() => period = p))]),
    if (channels) ('Kanal', [
      NohutChip(label: 'Hepsi', selected: channel == null, onTap: () => setState(() => channel = null)),
      for (final c in saleChannels) NohutChip(key: ValueKey('channel-$c'), label: _ch(c), selected: channel == c, onTap: () => setState(() => channel = c)),
    ]),
    if (channels) ('Sırala', [
      NohutChip(label: 'Adet', selected: !byMoney, onTap: () => setState(() => byMoney = false)),
      NohutChip(key: const ValueKey('sort-money'), label: 'Tutar', selected: byMoney, onTap: () => setState(() => byMoney = true)),
    ]),
  ];

  Widget _waiting(int waiting) => waiting == 0 ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(bottom: 14),
    child: NohutNote('Bağlanana kadar platformdaki adıyla ayrı sayılır.', title: '$waiting online ürün bağlı değil', actions: [
      FilledButton(key: const ValueKey('links-open'), onPressed: () => setState(() { tab = 'Eşleştirme'; onlyOpen = true; }), child: const Text('Şimdi Bağla'))]));

  Widget _best(ProductLinks links, int waiting) {
    final rows = productTotals(widget.state, from: _from, to: _today, channel: channel, byMoney: byMoney, links: links);
    final top = rows.isEmpty ? 1 : byMoney ? rows.first.cents : rows.first.qty;
    final qty = rows.fold<int>(0, (n, r) => n + r.qty), money = rows.fold<int>(0, (n, r) => n + r.cents);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _waiting(waiting),
      NohutFilters(rows: _filters()),
      const SizedBox(height: 14),
      if (rows.isEmpty) const NohutEmpty('Bu dönemde satış yok', icon: Icons.bar_chart_outlined, text: 'Başka bir dönem veya kanal seçin.')
      else _sheet(head: LedgerHead(title: 'En çok satan', size: 19, subtitle: '$qty adet · ${formatTry(money)}'), [
        for (final (i, r) in rows.take(60).indexed) LedgerLine(key: ValueKey('best-${r.key}'), label: r.name, rule: i < rows.length - 1 && i < 59,
          note: '${[for (final c in saleChannels) if (r.byChannel[c] != null) '${_ch(c)} ${r.byChannel[c]}'].join(' · ')}${r.linked ? '' : ' · bağlı değil'}',
          leading: SizedBox(width: 26, child: Text('${i + 1}', style: Ledger.figure(14, color: Ledger.muted))),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 110, child: LedgerBar(top <= 0 ? 0 : (byMoney ? r.cents : r.qty) / top)),
            SizedBox(width: 84, child: Text('${r.qty} adet', textAlign: TextAlign.end, style: Ledger.figure(15, weight: byMoney ? FontWeight.w500 : FontWeight.w700))),
            SizedBox(width: 112, child: Text(formatTry(r.cents), textAlign: TextAlign.end, style: Ledger.figure(15, weight: byMoney ? FontWeight.w700 : FontWeight.w500))),
          ])),
      ]),
      const SizedBox(height: 10),
      const LedgerNote('Masa, Gel-Al ve Trendyol tutarı ürünün kendi fiyatıdır (indirimden önce). Yemeksepeti ve Migros raporunda yalnız sipariş toplamı vardır; '
        'ürün tutarı menü fiyatına göre bölünür, yaklaşıktır.'),
    ]);
  }

  Widget _weak(ProductLinks links, int waiting) {
    final rows = weakProducts(widget.state, from: _from, to: _today, links: links);
    final never = rows.where((r) => r.qty == 0).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _waiting(waiting),
      NohutFilters(rows: _filters(channels: false)),
      const SizedBox(height: 14),
      if (rows.isEmpty) const NohutEmpty('Menüde satışta ürün yok', icon: Icons.menu_book_outlined)
      else _sheet(head: LedgerHead(title: 'Az satan', size: 19, subtitle: never == 0 ? 'Bu dönemde her ürün satıldı' : 'Bu dönemde hiç satılmayan: $never ürün'), [
        for (final (i, r) in rows.take(40).indexed) LedgerLine(key: ValueKey('weak-${r.product['id']}'), label: '${r.product['name']}', rule: i < rows.length - 1 && i < 39,
          note: 'Son satış: ${_day(r.last)} · Fiyat ${formatTry(cents(r.product['price']))}',
          trailing: r.qty == 0 ? const LedgerStatus('Satılmadı', Ledger.debit)
            : Text('${r.qty} adet · ${formatTry(r.cents)}', style: Ledger.figure(14.5))),
      ]),
    ]);
  }

  // ---- Eşleştirme

  Future<void> _link(PlatformName n, ProductLinks links) async {
    final result = await showDialog<ProductLink>(context: context, builder: (_) => _LinkDialog(name: n, links: links));
    if (result != null) widget.edit((s) => saveProductLink(s, n.platform, n.name, result));
  }

  String _parts(Map<int, int> parts, ProductLinks links) =>
      [for (final e in parts.entries) '${e.value > 1 ? '${e.value} × ' : ''}${links.nameOf(e.key)}'].join(' + ');

  Widget _linking(ProductLinks links, List<PlatformName> all) {
    final open = all.where((n) => n.link == null).toList();
    final rows = [for (final n in onlyOpen ? open : all) if (foldName(n.name).contains(foldName(query))) n];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      NohutFilters(rows: [('Göster', [
        NohutChip(label: 'Bağlı değil', count: '${open.length}', selected: onlyOpen, onTap: () => setState(() => onlyOpen = true)),
        NohutChip(key: const ValueKey('links-all'), label: 'Hepsi', count: '${all.length}', selected: !onlyOpen, onTap: () => setState(() => onlyOpen = false)),
        SizedBox(width: 240, child: TextField(onChanged: (v) => setState(() => query = v),
          decoration: const InputDecoration(isDense: true, hintText: 'Ürün ara', prefixIcon: Icon(Icons.search, size: 20)))),
      ])]),
      const SizedBox(height: 14),
      if (rows.isEmpty) NohutEmpty(all.isEmpty ? 'Henüz online ürün yok' : 'Hepsi bağlı', icon: Icons.link,
        text: all.isEmpty ? 'Trendyol siparişi veya Yemeksepeti / Migros raporu gelince isimler burada çıkar.' : 'Yeni bir isim gelirse burada görünür.')
      else _sheet(head: const LedgerHead(title: 'Platform adları', size: 19,
        subtitle: 'Her isim bir kez bağlanır, eski siparişler de sayılır. Platformdaki ad ve fiyat değişmez.'), [
        for (final (i, n) in rows.take(150).indexed) () {
          final guess = n.link == null ? links.suggest(n.name) : const <int, int>{};
          final link = n.link;
          return LedgerLine(key: ValueKey('link-${linkKey(n.platform, n.name)}'), label: n.name, rule: i < rows.length - 1,
            note: '${n.platform} · ${n.qty} adet · ${link == null ? (guess.isEmpty ? 'Benzer ürün bulunamadı' : 'Öneri: ${_parts(guess, links)}')
              : link.ignored ? 'Sayılmıyor' : _parts(link.parts, links)}',
            leading: Icon(link == null ? Icons.link_off : Icons.link, size: 20, color: link == null ? NohutBrand.warning : NohutBrand.success),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (guess.isNotEmpty) FilledButton(key: ValueKey('link-yes-${linkKey(n.platform, n.name)}'),
                onPressed: () => widget.edit((s) => saveProductLink(s, n.platform, n.name, ProductLink(guess))), child: const Text('Doğru')),
              TextButton(key: ValueKey('link-edit-${linkKey(n.platform, n.name)}'), onPressed: () => _link(n, links),
                child: Text(link == null ? 'Seç' : 'Değiştir')),
            ]));
        }(),
      ]),
    ]);
  }

  // ---- Stok

  Future<void> _item([StockItem? old]) async {
    final name = TextEditingController(text: old?.name), warn = TextEditingController(text: old == null ? '' : stockAmount(old.warnAt, old.unit).replaceAll('.', ','));
    final first = TextEditingController();
    var unit = old?.unit ?? 'g';
    String? error;
    await showDialog<void>(context: context, builder: (d) => StatefulBuilder(builder: (d, set) => AlertDialog(
      title: NoticeTitle(old == null ? 'Yeni malzeme' : old.name, kicker: 'STOK', icon: Icons.inventory_2_outlined),
      content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const ValueKey('stock-name'), controller: name, decoration: const InputDecoration(labelText: 'Malzeme (örnek: Nohut)')),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('Ölçü:'),
          for (final (id, label) in const [('g', 'Gram / kg'), ('ml', 'ml / Litre'), ('adet', 'Adet')])
            NohutChip(label: label, selected: unit == id, onTap: () => set(() => unit = id)),
        ]),
        const SizedBox(height: 12),
        if (old == null) ...[
          TextField(key: const ValueKey('stock-first'), controller: first, decoration: InputDecoration(labelText: 'Şu an ne kadar var', hintText: unit == 'adet' ? '40' : unit == 'g' ? '5 kg' : '2 L')),
          const SizedBox(height: 12),
        ],
        TextField(key: const ValueKey('stock-warn'), controller: warn, decoration: InputDecoration(labelText: 'Bu miktara inince uyar', hintText: unit == 'adet' ? '10' : unit == 'g' ? '1 kg' : '500 ml')),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: NohutNote(error!, tone: NoticeTone.danger)),
      ])),
      actions: [
        if (old != null) TextButton(onPressed: () async {
          if (!await askNotice(d, 'Malzemeyi çıkar', '${old.name} listeden ve tariflerden çıkar.', confirm: 'Çıkar', tone: NoticeTone.warning)) return;
          if (widget.edit((s) => removeStockItem(s, old.id)) && d.mounted) Navigator.pop(d);
        }, child: const Text('Listeden Çıkar')),
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('stock-save'), onPressed: () {
          final w = warn.text.trim().isEmpty ? 0 : parseStockAmount(warn.text, unit);
          final f = first.text.trim().isEmpty ? null : parseStockAmount(first.text, unit);
          if (w == null || first.text.trim().isNotEmpty && f == null) { set(() => error = 'Miktarı “1,5 kg” gibi yazın.'); return; }
          final ok = widget.edit((s) {
            final id = saveStockItem(s, id: old?.id, name: name.text, unit: unit, warnAt: w);
            if (f != null) addStockMove(s, item: id, kind: 'count', qty: f);
          });
          if (ok) Navigator.pop(d);
        }, child: const Text('Kaydet')),
      ])));
  }

  Future<void> _move(StockItem item, String kind) async {
    final qty = TextEditingController(), note = TextEditingController();
    String? error;
    final title = switch (kind) { 'buy' => 'Alındı', 'waste' => 'Fire', _ => 'Sayım' };
    await showDialog<void>(context: context, builder: (d) => StatefulBuilder(builder: (d, set) => AlertDialog(
      title: NoticeTitle('${item.name} · $title', kicker: 'STOK', icon: kind == 'buy' ? Icons.add_shopping_cart : kind == 'waste' ? Icons.delete_sweep_outlined : Icons.scale_outlined),
      content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(item.counted ? 'Programa göre kalan: ${stockAmount(item.left, item.unit)}' : 'Henüz sayılmadı.', style: Ledger.small),
        const SizedBox(height: 10),
        TextField(key: const ValueKey('stock-qty'), controller: qty, autofocus: true, decoration: InputDecoration(
          labelText: switch (kind) { 'buy' => 'Ne kadar alındı', 'waste' => 'Ne kadar atıldı', _ => 'Gerçekte ne kadar var' }, hintText: item.unit == 'adet' ? '20' : item.unit == 'g' ? '2,5 kg' : '1 L')),
        const SizedBox(height: 10),
        TextField(controller: note, decoration: const InputDecoration(labelText: 'Not (isteğe bağlı)')),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: NohutNote(error!, tone: NoticeTone.danger)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('stock-move-save'), onPressed: () {
          final v = parseStockAmount(qty.text, item.unit);
          if (v == null) { set(() => error = 'Miktarı “${item.unit == 'adet' ? '20' : item.unit == 'g' ? '2,5 kg' : '1 L'}” gibi yazın.'); return; }
          if (widget.edit((s) => addStockMove(s, item: item.id, kind: kind, qty: v, note: note.text))) Navigator.pop(d);
        }, child: const Text('Kaydet')),
      ])));
  }

  Widget _stock(List<StockItem> items) {
    final low = items.where((i) => i.low).length;
    if (items.isEmpty) {
      return NohutEmpty('Stok henüz boş', icon: Icons.inventory_2_outlined,
        text: 'Önce malzemeleri ekleyin, sonra Tarifler’de her yemeğe ne kadar gittiğini yazın. Her siparişte kendiliğinden düşer.',
        action: FilledButton.icon(key: const ValueKey('stock-add'), onPressed: () => _item(), icon: const Icon(Icons.add, size: 18), label: const Text('Malzeme Ekle')));
    }
    return _sheet(head: LedgerHead(title: 'Malzemeler', size: 19,
      subtitle: low == 0 ? 'Azalan malzeme yok' : '$low malzeme azaldı',
      trailing: FilledButton.icon(key: const ValueKey('stock-add'), onPressed: () => _item(), icon: const Icon(Icons.add, size: 18), label: const Text('Malzeme Ekle'))), [
      for (final (i, s) in items.indexed) InkWell(onTap: () => _item(s), child: LedgerLine(key: ValueKey('stock-${s.id}'), label: s.name, rule: i < items.length - 1,
        note: !s.counted ? 'Henüz sayılmadı' : s.daysLeft == null ? 'Son 7 günde kullanılmadı'
          : 'Günde yaklaşık ${stockAmount(s.usedPerDay, s.unit)} · ${s.daysLeft == 0 ? 'bugün biter' : '${s.daysLeft} gün yeter'}',
        leading: Icon(s.low ? Icons.warning_amber_rounded : Icons.inventory_2_outlined, size: 20, color: s.low ? NohutBrand.danger : NohutBrand.green),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(s.counted ? stockAmount(s.left, s.unit) : '—', style: Ledger.figure(16, color: s.low ? NohutBrand.danger : Ledger.ink)),
          const SizedBox(width: 10),
          OutlinedButton(key: ValueKey('stock-buy-${s.id}'), onPressed: () => _move(s, 'buy'), child: const Text('Alındı')),
          PopupMenuButton<String>(key: ValueKey('stock-more-${s.id}'), tooltip: 'Diğer işlemler', onSelected: (v) => v == 'edit' ? _item(s) : _move(s, v),
            itemBuilder: (_) => const [PopupMenuItem(value: 'count', child: Text('Sayım: gerçek miktarı yaz')), PopupMenuItem(value: 'waste', child: Text('Fire: atılanı yaz')),
              PopupMenuItem(value: 'edit', child: Text('Düzenle'))]),
        ]))),
    ]);
  }

  Future<void> _recipe(Json product, List<StockItem> items, Map<int, num> old) async {
    final fields = {for (final i in items) i.id: TextEditingController(text: old[i.id] == null ? '' : stockAmount(old[i.id]!, i.unit))};
    String? error;
    await showDialog<void>(context: context, builder: (d) => StatefulBuilder(builder: (d, set) => AlertDialog(
      title: NoticeTitle('${product['name']}', kicker: 'BİR PORSİYONA GİDEN', icon: Icons.restaurant_menu),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Kullanılmayan malzemeyi boş bırakın.', style: Ledger.small),
        for (final i in items) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
          Expanded(child: Text(i.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
          SizedBox(width: 130, child: TextField(key: ValueKey('recipe-${i.id}'), controller: fields[i.id], textAlign: TextAlign.end,
            decoration: InputDecoration(isDense: true, hintText: i.unit == 'adet' ? '1' : i.unit == 'g' ? '80 g' : '30 ml'))),
        ])),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 10), child: NohutNote(error!, tone: NoticeTone.danger)),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('recipe-save'), onPressed: () {
          final parts = <int, num>{};
          for (final i in items) {
            final text = fields[i.id]!.text.trim();
            if (text.isEmpty) continue;
            final v = parseStockAmount(text, i.unit);
            if (v == null) { set(() => error = '${i.name}: miktarı “${i.unit == 'adet' ? '1' : i.unit == 'g' ? '80 g' : '30 ml'}” gibi yazın.'); return; }
            parts[i.id] = v;
          }
          if (widget.edit((s) => saveRecipe(s, product['id'] as int, parts))) Navigator.pop(d);
        }, child: const Text('Kaydet')),
      ])));
  }

  Widget _recipes(ProductLinks links, List<StockItem> items) {
    if (items.isEmpty) return const NohutEmpty('Önce malzeme ekleyin', icon: Icons.inventory_2_outlined, text: 'Stok sekmesinde nohut, lavaş, tahin gibi malzemeleri yazın.');
    final recipes = stockRecipes(widget.state), names = {for (final i in items) i.id: i};
    final sold = {for (final t in productTotals(widget.state, from: istanbulDay(_now.subtract(const Duration(days: 29))), links: links)) if (t.productId != null) t.productId!: t.qty};
    final rows = [for (final p in links.products) if (p['active'] != false && foldName('${p['name']}').contains(foldName(query))) p]
      ..sort((a, b) => (sold[b['id']] ?? 0) != (sold[a['id']] ?? 0) ? (sold[b['id']] ?? 0).compareTo(sold[a['id']] ?? 0) : '${a['name']}'.compareTo('${b['name']}'));
    final missing = rows.where((p) => recipes[p['id']] == null).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(onChanged: (v) => setState(() => query = v), decoration: const InputDecoration(isDense: true, hintText: 'Yemek ara', prefixIcon: Icon(Icons.search, size: 20))),
      const SizedBox(height: 12),
      _sheet(head: LedgerHead(title: 'Tarifler', size: 19, subtitle: missing == 0 ? 'Her yemeğin tarifi var' : 'En çok satandan başlayın · $missing yemeğin tarifi yok, stoktan düşmez'), [
        for (final (i, p) in rows.indexed) InkWell(key: ValueKey('recipe-row-${p['id']}'), onTap: () => _recipe(p, items, recipes[p['id']] ?? const {}),
          child: LedgerLine(label: '${p['name']}', rule: i < rows.length - 1,
            note: recipes[p['id']] == null ? 'Tarif yok' : [for (final e in recipes[p['id']]!.entries) if (names[e.key] case final item?) '${item.name} ${stockAmount(e.value, item.unit)}'].join(' · '),
            leading: Icon(recipes[p['id']] == null ? Icons.radio_button_unchecked : Icons.check_circle, size: 20,
              color: recipes[p['id']] == null ? Ledger.muted : NohutBrand.success),
            trailing: const Icon(Icons.chevron_right, size: 18, color: Ledger.muted))),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final links = ProductLinks(widget.state), names = platformNames(widget.state, links: links);
    final waiting = names.where((n) => n.link == null).length;
    final items = tab == 'Stok' || tab == 'Tarifler' ? stockItems(widget.state, now: _now) : const <StockItem>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const NohutBar(kicker: 'Satış ve malzeme', subtitle: 'Masa, Gel-Al, Trendyol, Yemeksepeti ve Migros birlikte.'),
      const SizedBox(height: 8),
      LedgerTabs(keyPrefix: 'products-tab-', selected: tab, tabs: const ['En Çok Satan', 'Az Satan', 'Eşleştirme', 'Stok', 'Tarifler'],
        counts: {if (waiting > 0) 'Eşleştirme': '$waiting'}, onSelect: (t) => setState(() { tab = t; query = ''; })),
      const SizedBox(height: 18),
      switch (tab) {
        'Az Satan' => _weak(links, waiting),
        'Eşleştirme' => _linking(links, names),
        'Stok' => _stock(items),
        'Tarifler' => _recipes(links, items),
        _ => _best(links, waiting),
      },
    ]);
  }
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({required this.name, required this.links});
  final PlatformName name;
  final ProductLinks links;
  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  late final parts = {...(widget.name.link?.parts ?? widget.links.suggest(widget.name.name))};
  String query = '';

  @override
  Widget build(BuildContext context) {
    final rows = [for (final p in widget.links.products)
      if ((p['active'] != false || parts.containsKey(p['id'])) && foldName('${p['name']}').contains(foldName(query))) p]
      ..sort((a, b) => parts.containsKey(a['id']) != parts.containsKey(b['id']) ? (parts.containsKey(a['id']) ? -1 : 1) : '${a['name']}'.compareTo('${b['name']}'));
    return AlertDialog(
      title: NoticeTitle(widget.name.name, kicker: widget.name.platform.toUpperCase(), icon: Icons.link),
      content: SizedBox(width: 520, height: MediaQuery.sizeOf(context).height * .6, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Bu isim hangi ürün? Menü ise içindekilerin hepsini seçin (Dürüm + Ayran).', style: Ledger.small),
        const SizedBox(height: 10),
        TextField(key: const ValueKey('link-search'), autofocus: true, onChanged: (v) => setState(() => query = v),
          decoration: const InputDecoration(isDense: true, hintText: 'Nohut ürünü ara', prefixIcon: Icon(Icons.search, size: 20))),
        const SizedBox(height: 6),
        Expanded(child: Material(type: MaterialType.transparency, child: ListView(children: [
          for (final p in rows) () {
            final id = p['id'] as int, n = parts[id] ?? 0;
            return ListTile(key: ValueKey('link-pick-$id'), dense: true, selected: n > 0, contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: Icon(n > 0 ? Icons.check_box : Icons.check_box_outline_blank, color: n > 0 ? NohutBrand.green : Ledger.muted),
              title: Text('${p['name']}', style: const TextStyle(fontSize: 14.5)),
              onTap: () => setState(() => n > 0 ? parts.remove(id) : parts[id] = 1),
              trailing: n == 0 ? null : Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: 'Azalt', onPressed: n < 2 ? null : () => setState(() => parts[id] = n - 1), icon: const Icon(Icons.remove, size: 18)),
                Text('$n', style: Ledger.figure(15)),
                IconButton(tooltip: 'Artır', onPressed: n > 19 ? null : () => setState(() => parts[id] = n + 1), icon: const Icon(Icons.add, size: 18)),
              ]));
          }(),
        ]))),
      ])),
      actions: [
        TextButton(key: const ValueKey('link-ignore'), onPressed: () => Navigator.pop(context, const ProductLink({}, ignored: true)), child: const Text('Sayma')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('link-save'), onPressed: parts.isEmpty ? null : () => Navigator.pop(context, ProductLink(parts)), child: const Text('Bağla')),
      ]);
  }
}
