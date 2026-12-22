import 'package:flutter/material.dart';
import 'package:nohut_core/dish_options.dart';

import 'pos_logic.dart';
import 'brand.dart';
import 'campaign_menu.dart';
import 'operations_ui.dart';

List<String> ingredientChoices(String name, [String description = '']) {
  final text = description.toLowerCase();
  final known = [
    'Falafel',
    'Humus',
    'Marul',
    'Domates',
    'Salatalık',
    'Nane',
    'Tarator sosu',
    'Mütebbel',
    'Babagannuş',
    'Sarma',
    'Kibbe',
    'Patates',
    'Patlıcan',
    'Yoğurt',
    'Tahin',
    'Sarımsak',
    'Sembusek',
  ];
  final found = known.where((s) => text.contains(s.toLowerCase())).toList();
  if (isWrap(name)) {
    // The owner's list first, then what this Dürüm's description adds.
    const same = {'Marul', 'Tarator sosu', 'Tahin'};
    return {...wrapRemovals, 'Humus', ...found.where((f) => !same.contains(f))}.toList();
  }
  if (found.isNotEmpty) return found;
  if (name.contains('Tabağı'))
    return ['Falafel', 'Humus', 'Sarma', 'Sembusek', 'Kibbe'];
  if (name.contains('Salata') || name == 'Fettuş' || name == 'Tabbule')
    return ['Domates', 'Salatalık', 'Marul', 'Sos'];
  return [];
}

void applyLineCustomization(
  Json line,
  int adjustment,
  String note,
  List<String> removed,
) {
  final base = cents(line['basePrice'] ?? line['price']);
  final componentDelta = componentExtraCents(line);
  if (adjustment.abs() > 10000000 ||
      base + adjustment + componentDelta < 0 ||
      note.length > 500 ||
      removed.length > 50 ||
      removed.any((s) => s.length > 100))
    throw const FormatException('Fiyat farkı / not / malzeme geçersiz');
  if (adjustment != 0 && note.trim().isEmpty)
    throw const FormatException('Fiyat farkının nedenini not edin');
  line['basePrice'] = fromCents(base);
  line['adjustmentCents'] = adjustment;
  line['price'] = fromCents(base + adjustment + componentDelta);
  line['note'] = note;
  line['removed'] = removed;
}

Future<Json?> customizeLineDialog(
  BuildContext context,
  Json line, {
  String description = '',
  bool fixedQuantity = false,
}) => asMaps(line['components']).isNotEmpty
    ? customizeMenuDialog(context, line, split: false).then((lines) => lines?.first)
    : showDialog<Json>(
  context: context,
  builder: (_) => _CustomizationDialog(
    line: line,
    description: description,
    fixedQuantity: fixedQuantity,
  ),
);

/// The price part of a line's options: half a portion and a discount.
class PriceOptions extends StatelessWidget {
  const PriceOptions({super.key, required this.half, required this.cut, required this.onHalf, required this.onCut,
    this.allowHalf = true, this.id = '', this.label = 'Ürün indirimi'});
  final String label;
  final bool half, allowHalf;
  final int cut;
  final ValueChanged<bool> onHalf;
  final ValueChanged<int> onCut;
  final String id;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    if (allowHalf) Padding(padding: const EdgeInsets.only(bottom: 6), child: FilterChip(key: ValueKey('half$id'),
      label: const Text('$halfPortion · yarı fiyat'), selected: half, onSelected: onHalf)),
    Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
    Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    for (final p in {...productCuts, if (cut > 0) cut}) ChoiceChip(key: ValueKey('cut$id-$p'), showCheckmark: false,
      label: Text('%$p'), selected: cut == p, onSelected: (on) => onCut(on ? p : 0)),
    ]),
  ]);
}

/// A campaign line: the whole menu and one section per product in it. Returns
/// the lines that replace it (two menus may differ), or null.
Future<List<Json>?> customizeMenuDialog(BuildContext context, Json line, {bool split = true}) =>
    showDialog<List<Json>>(context: context, builder: (_) => _MenuDialog(line: line, split: split));

class _MenuDialog extends StatefulWidget {
  const _MenuDialog({required this.line, required this.split});
  final Json line;
  final bool split;
  @override
  State<_MenuDialog> createState() => _MenuDialogState();
}

class _MenuDialogState extends State<_MenuDialog> {
  late final parts = asMaps(widget.line['components']).map(copyJson).toList();
  late int qty = widget.line['qty'] as int? ?? 1;
  late final bool each = widget.split && qty > 1 && qty <= UnitChoices.maxPieces;
  late final m = MenuChoices(each ? qty : 1, parts.length, (p) {
    final l = p == 0 ? widget.line : parts[p - 1];
    return UnitChoice.ofLine(note: '${l['note'] ?? ''}', removed: (l['removed'] as List? ?? []).cast<String>(),
        wrap: p > 0 && isWrap(l['name']));
  });
  String? error;

  /// A difference typed by hand earlier stays unless a discount replaces it.
  int _delta(Json line, UnitChoice c) => c.price.changesPrice ? c.price.delta(cents(line['basePrice'] ?? line['price']))
      : priceOfNote('${line['note'] ?? ''}').changesPrice ? 0 : line['adjustmentCents'] as int? ?? 0;

  Json _line(int count, List<UnitChoice> c) {
    final l = copyJson(widget.line)..['qty'] = count;
    l['components'] = mergeCampaignComponents(asMaps(widget.line['components']), [
      for (var i = 0; i < parts.length; i++)
        {...parts[i], 'note': c[i + 1].fullNote, 'removed': c[i + 1].allRemoved, 'adjustmentCents': _delta(parts[i], c[i + 1])},
    ]);
    applyLineCustomization(l, _delta(widget.line, c[0]), c[0].fullNote, c[0].allRemoved);
    return l;
  }

  void _save() {
    try {
      Navigator.pop(context, each ? [for (final g in m.groups) _line(g.qty, g.choices)] : [_line(qty, m.shown)]);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  int get _total {
    try {
      return each ? m.menus.fold(0, (n, c) => n + cents(_line(1, c)['price'])) : cents(_line(1, m.shown)['price']) * qty;
    } on FormatException {
      return 0;
    }
  }

  Widget _section(int p) {
    final c = m.shown[p], whole = p == 0, l = whole ? widget.line : parts[p - 1];
    final wrap = !whole && isWrap(l['name']);
    final choices = whole ? <String>{} : {...ingredientChoices('${l['name']}', campaignText(l['description'])), ...c.removed};
    return Container(
      key: ValueKey('menu-part-$p'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: whole ? NohutBrand.fill : Colors.white,
        borderRadius: BorderRadius.circular(12), border: Border.all(color: NohutBrand.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(whole ? 'Tüm menü' : '$p. ${l['name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 8),
        if (choices.isNotEmpty) ...[
          const Text('Çıkarmak için dokunun', style: TextStyle(fontSize: 12.5)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final name in choices) FilterChip(label: Text(name), selected: c.removed.contains(name),
              onSelected: (on) => setState(() => on ? c.removed.add(name) : c.removed.remove(name))),
          ]),
          const SizedBox(height: 8),
        ],
        if (wrap) ...[
          Wrap(spacing: 6, children: [
            for (final s in spiceLevels) ChoiceChip(key: ValueKey('spice-$p-$s'), label: Text(s), selected: c.spice == s,
              onSelected: (on) => setState(() => c.spice = on ? s : null)),
          ]),
          const SizedBox(height: 8),
        ],
        PriceOptions(id: '-$p', label: p == 0 ? 'Menü indirimi' : 'Ürün indirimi', allowHalf: false, half: false, cut: c.cut, onHalf: (_) {}, onCut: (v) => setState(() => c.cut = v)),
        const SizedBox(height: 8),
        TextFormField(key: ValueKey('menu-note-${m.at}-$p'), initialValue: c.note, maxLength: 400, onChanged: (v) => c.note = v,
          decoration: InputDecoration(labelText: whole ? 'Menü notu' : '${l['name']} notu', counterText: '')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(each ? '${widget.line['name']} · $qty adet' : '${widget.line['name']}'),
    content: SizedBox(width: 620, child: SingleChildScrollView(child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (each) Wrap(spacing: 8, runSpacing: 6, children: [
          for (var i = 0; i < m.menus.length; i++) ChoiceChip(key: ValueKey('unit-$i'), showCheckmark: false,
            label: Text('${i + 1}. menü', style: const TextStyle(fontWeight: FontWeight.w800)),
            avatar: m.menus[i].any((c) => c.changed) ? const Icon(Icons.edit, size: 16) : null,
            selected: m.at == i, onSelected: (_) => setState(() => m.at = i)),
        ]) else Row(children: [
          const Expanded(child: Text('Adet', style: TextStyle(fontWeight: FontWeight.w700))),
          IconButton(tooltip: 'Azalt', onPressed: qty > 0 ? () => setState(() => qty--) : null, icon: const Icon(Icons.remove)),
          Text(qty == 0 ? 'Kaldır' : '$qty', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          IconButton(tooltip: 'Artır', onPressed: qty < 1000 ? () => setState(() => qty++) : null, icon: const Icon(Icons.add)),
        ]),
        for (var p = 1; p <= parts.length; p++) _section(p),
        _section(0),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: const TextStyle(color: NohutBrand.danger))),
      ]))),
    actions: [
      Text(formatTry(_total), key: const ValueKey('menu-total'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
      FilledButton(onPressed: _save, child: const Text('Kaydet')),
    ],
  );
}

/// Several pieces of one cart line, each with its own removals, heat and note
/// (tabs 1, 2, … Hepsi). Returns the lines that replace it, or null.
Future<List<Json>?> customizeUnitsDialog(BuildContext context, Json line, {String description = ''}) =>
    showDialog<List<Json>>(context: context, builder: (_) => _UnitsDialog(line: line, description: description));

class _UnitsDialog extends StatefulWidget {
  const _UnitsDialog({required this.line, required this.description});
  final Json line;
  final String description;
  @override
  State<_UnitsDialog> createState() => _UnitsDialogState();
}

class _UnitsDialogState extends State<_UnitsDialog> {
  late final wrap = isWrap(widget.line['name'], widget.line['category']);
  late final u = UnitChoices(widget.line['qty'] as int, () => UnitChoice.ofLine(note: '${widget.line['note'] ?? ''}',
      removed: (widget.line['removed'] as List? ?? []).cast<String>(), wrap: wrap));
  late final choices = {...ingredientChoices('${widget.line['name']}', widget.description), ...u.units.first.removed};
  late final note = TextEditingController(text: u.note), other = TextEditingController();
  String? error;

  @override
  void dispose() {
    note.dispose();
    other.dispose();
    super.dispose();
  }

  void _pick(int? i) => setState(() {
    u.at = i;
    note.text = u.note;
    other.text = u.other;
  });

  void _save() {
    try {
      final typed = priceOfNote('${widget.line['note'] ?? ''}').changesPrice ? 0 : widget.line['adjustmentCents'] as int? ?? 0;
      final base = cents(widget.line['basePrice'] ?? widget.line['price']);
      Navigator.pop(context, [for (final g in u.groups) () {
        final l = copyJson(widget.line)..['qty'] = g.qty;
        applyLineCustomization(l, g.choice.price.changesPrice ? g.choice.price.delta(base) : typed, g.choice.fullNote, g.choice.allRemoved);
        return l;
      }()]);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget title(String s) => Padding(padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Text(s, style: const TextStyle(fontWeight: FontWeight.w800)));
    Widget tab(Key key, String text, int? i, bool mark) => ChoiceChip(key: key, showCheckmark: false,
        label: Text(text, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
        avatar: mark ? const Icon(Icons.edit, size: 16) : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        selected: u.at == i, onSelected: (_) => _pick(i));
    return AlertDialog(
      title: Text('${widget.line['name']} · ${widget.line['qty']} adet'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          title('Hangisi?'),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (var i = 0; i < u.units.length; i++) tab(ValueKey('unit-$i'), '${i + 1}.', i, u.units[i].changed),
            tab(const ValueKey('unit-all'), 'Hepsi', null, false),
          ]),
          if (choices.isNotEmpty) title('Çıkarmak için dokunun'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final name in choices) FilterChip(label: Text(name), selected: u.removedNow(name),
                onSelected: (on) => setState(() => u.setRemoved(name, on))),
          ]),
          if (wrap) ...[
            title('Acı'),
            Wrap(spacing: 6, children: [
              for (final s in spiceLevels) ChoiceChip(key: ValueKey('spice-$s'), label: Text(s), selected: u.spice == s,
                  onSelected: (on) => setState(() => u.setSpice(on ? s : null))),
            ]),
          ],
          title('Fiyat'),
          PriceOptions(half: u.half, cut: u.cut, onHalf: (v) => setState(() => u.setHalf(v)), onCut: (v) => setState(() => u.setCut(v))),
          const SizedBox(height: 14),
          TextField(controller: other, onChanged: u.setOther,
              decoration: const InputDecoration(labelText: 'Diğer çıkarılacaklar (virgülle)')),
          const SizedBox(height: 10),
          TextField(key: const ValueKey('customization-note'), controller: note, onChanged: u.setNote, maxLines: 2,
              maxLength: 480, decoration: const InputDecoration(labelText: 'Değişiklik / özel istek notu')),
          if (error != null) Text(error!, style: const TextStyle(color: NohutBrand.danger)),
        ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(onPressed: _save, child: const Text('Kaydet')),
      ],
    );
  }
}

class _CustomizationDialog extends StatefulWidget {
  const _CustomizationDialog({
    required this.line,
    required this.description,
    this.fixedQuantity = false,
  });
  final Json line;
  final bool fixedQuantity;
  final String description;
  @override
  State<_CustomizationDialog> createState() => _CustomizationDialogState();
}

class _CustomizationDialogState extends State<_CustomizationDialog> {
  Json get line => widget.line;
  String get description => widget.description;
  late final TextEditingController note, extra, qty, other;
  late final Set<String> removed, choices;
  String? error, spice;
  bool get wrap => isWrap(line['name'], line['category']);
  bool half = false;
  int cut = 0;
  @override
  void initState() {
    super.initState();
    final written = '${line['note'] ?? ''}';
    if (wrap) spice = spiceOf(written);
    final price = PriceNote.of(wrap ? noteWithoutSpice(written) : written);
    half = price.half;
    cut = price.cut;
    note = TextEditingController(text: price.text);
    extra = TextEditingController(
      text:
          (line['adjustmentCents'] is int && !price.changesPrice
                  ? (line['adjustmentCents'] as int) / 100
                  : 0)
              .toString(),
    );
    qty = TextEditingController(text: '${line['qty'] ?? 1}');
    other = TextEditingController();
    removed = Set<String>.from((line['removed'] as List? ?? []).cast<String>());
    choices = {
      ...ingredientChoices('${line['name']}', description),
      ...removed,
    };
  }

  @override
  void dispose() {
    note.dispose();
    extra.dispose();
    qty.dispose();
    other.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${line['name']}'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: qty,
              enabled: !widget.fixedQuantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Adet (0 = kaldır)'),
            ),
            const SizedBox(height: 10),
            if (choices.isNotEmpty) const Text('Çıkarmak için dokunun'),
            Wrap(
              spacing: 6,
              children: [
                for (final name in choices)
                  FilterChip(
                    label: Text(name),
                    selected: removed.contains(name),
                    onSelected: (v) => setState(
                      () => v ? removed.add(name) : removed.remove(name),
                    ),
                  ),
              ],
            ),
            if (wrap) ...[
              const SizedBox(height: 10),
              const Text('Acı'),
              Wrap(spacing: 6, children: [
                for (final s in spiceLevels)
                  ChoiceChip(key: ValueKey('spice-$s'), label: Text(s), selected: spice == s,
                      onSelected: (on) => setState(() => spice = on ? s : null)),
              ]),
            ],
            const SizedBox(height: 10),
            PriceOptions(half: half, cut: cut, onHalf: (v) => setState(() => half = v), onCut: (v) => setState(() => cut = v)),
            const SizedBox(height: 10),
            TextField(
              controller: other,
              decoration: const InputDecoration(
                labelText: 'Diğer çıkarılacaklar (virgülle)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('customization-note'),
              controller: note,
              maxLines: 2,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Değişiklik / özel istek notu',
              ),
            ),
            TextField(
              controller: extra,
              enabled: !half && cut == 0,
              keyboardType: const TextInputType.numberWithOptions(
                signed: true,
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Her adet için fark (₺): + ekle / − indir',
              ),
            ),
            if (error != null)
              Text(error!, style: const TextStyle(color: NohutBrand.danger)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: () {
          try {
            final raw = extra.text.trim();
            final negative = raw.startsWith('-');
            final amount =
                parseMoney(raw.replaceFirst(RegExp(r'^[+−-]'), '')) *
                (negative || raw.startsWith('−') ? -1 : 1);
            final count = int.tryParse(qty.text);
            if (count == null || count < 0 || count > 1000)
              throw const FormatException('Adet 0–1000');
            final result = copyJson(line)..['qty'] = count;
            final price = PriceNote(half: half, cut: cut, text: note.text);
            applyLineCustomization(result, price.changesPrice ? price.delta(cents(line['basePrice'] ?? line['price'])) : amount,
                wrap ? noteWithSpice(price.full, spice) : price.full, [
              ...removed,
              ...other.text
                  .split(',')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty),
            ]);
            Navigator.pop(context, result);
          } catch (e) {
            setState(() => error = '$e');
          }
        },
        child: const Text('Kaydet'),
      ),
    ],
  );
}
