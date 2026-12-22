import 'package:flutter/material.dart';
import 'package:nohut_core/dish_options.dart';

import 'pos_logic.dart';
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
}) => showDialog<Json>(
  context: context,
  builder: (_) => _CustomizationDialog(
    line: line,
    description: description,
    fixedQuantity: fixedQuantity,
  ),
);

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
  late final u = UnitChoices(widget.line['qty'] as int, () {
    final written = '${widget.line['note'] ?? ''}';
    return UnitChoice(removed: (widget.line['removed'] as List? ?? []).cast<String>(),
        spice: wrap ? spiceOf(written) : null, note: wrap ? noteWithoutSpice(written) : written);
  });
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
      final adjustment = widget.line['adjustmentCents'];
      Navigator.pop(context, [for (final g in u.groups) () {
        final l = copyJson(widget.line)..['qty'] = g.qty;
        applyLineCustomization(l, adjustment is int ? adjustment : 0, g.choice.fullNote, g.choice.allRemoved);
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
    bool changed(UnitChoice c) => c.allRemoved.isNotEmpty || c.fullNote.isNotEmpty;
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
            for (var i = 0; i < u.units.length; i++) tab(ValueKey('unit-$i'), '${i + 1}.', i, changed(u.units[i])),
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
          const SizedBox(height: 14),
          TextField(controller: other, onChanged: u.setOther,
              decoration: const InputDecoration(labelText: 'Diğer çıkarılacaklar (virgülle)')),
          const SizedBox(height: 10),
          TextField(key: const ValueKey('customization-note'), controller: note, onChanged: u.setNote, maxLines: 2,
              maxLength: 480, decoration: const InputDecoration(labelText: 'Değişiklik / özel istek notu')),
          if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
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
  late List<Json> components;
  @override
  void initState() {
    super.initState();
    components = asMaps(line['components']).map(copyJson).toList();
    final written = '${line['note'] ?? ''}';
    if (wrap) spice = spiceOf(written);
    note = TextEditingController(text: wrap ? noteWithoutSpice(written) : written);
    extra = TextEditingController(
      text:
          (line['adjustmentCents'] is int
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
            for (var i = 0; i < components.length; i++)
              ListTile(
                title: Text(
                  (i + 1).toString() + '. ' + components[i]['name'].toString(),
                ),
                subtitle: Text(campaignComponentDetails(components[i])),
                trailing: const Icon(Icons.tune),
                onTap: () async {
                  final result = await customizeLineDialog(
                    context,
                    components[i],
                    description: campaignText(components[i]['description']),
                    fixedQuantity: true,
                  );
                  if (result != null && mounted)
                    setState(() => components[i] = result);
                },
              ),
            TextField(
              controller: qty,
              enabled: !widget.fixedQuantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Adet (0 = kaldır)'),
            ),
            const Text('Çıkarmak için dokunun'),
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
            TextField(
              controller: other,
              decoration: const InputDecoration(
                labelText: 'Diğer çıkarılacaklar (virgülle)',
              ),
            ),
            TextField(
              key: const ValueKey('customization-note'),
              controller: note,
              maxLines: 3,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Değişiklik / özel istek notu',
              ),
            ),
            TextField(
              controller: extra,
              keyboardType: const TextInputType.numberWithOptions(
                signed: true,
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Her adet için fark (₺): + ekle / − indir',
              ),
            ),
            if (error != null)
              Text(error!, style: const TextStyle(color: Colors.red)),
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
            if (components.isNotEmpty)
              result['components'] = mergeCampaignComponents(
                asMaps(line['components']),
                components,
              );
            applyLineCustomization(result, amount, wrap ? noteWithSpice(note.text, spice) : note.text, [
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
