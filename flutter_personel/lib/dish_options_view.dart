import 'package:nohut_core/dish_options.dart';

import 'tr.dart';
import 'models.dart';
import 'pos_api.dart' show money;
import 'style.dart';

/// "Çıkar" and "Acı" as buttons for a Dürüm.
class WrapOptions extends StatelessWidget {
  const WrapOptions({super.key, required this.removed, required this.spice, required this.onSpice, required this.onRemoved, this.id = ''});
  final String id;
  final Set<String> removed;
  final String? spice;
  final ValueChanged<String?> onSpice;
  final void Function(String name, bool on) onRemoved;

  @override
  Widget build(BuildContext context) {
    Widget title(String t) => Padding(padding: const EdgeInsets.only(top: 6, bottom: 6),
      child: Text(t, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      title('Çıkar'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final r in {...wrapRemovals, ...removed}) FilterChip(key: ValueKey('remove$id-$r'), label: Text(r), selected: removed.contains(r),
          showCheckmark: false, avatar: removed.contains(r) ? Icon(Icons.close, size: 17, color: context.nohut.danger) : null,
          labelStyle: TextStyle(fontWeight: FontWeight.w600, decoration: removed.contains(r) ? TextDecoration.lineThrough : null),
          onSelected: (on) => onRemoved(r, on)),
      ]),
      title('Acı'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final s in spiceLevels) ChoiceChip(key: ValueKey('spice$id-$s'), label: Text(s), selected: spice == s, showCheckmark: false,
          avatar: s == 'Acısız' ? null : Icon(Icons.local_fire_department_outlined, size: 17, color: context.nohut.danger),
          labelStyle: const TextStyle(fontWeight: FontWeight.w600),
          onSelected: (on) => onSpice(on ? s : null)),
      ]),
    ]);
  }
}

/// 1 · 2 · … · Hepsi, with a mark on pieces that already differ.
class UnitTabs extends StatelessWidget {
  const UnitTabs({super.key, required this.choices, required this.onPick});
  final UnitChoices choices;
  final ValueChanged<int?> onPick;
  @override
  Widget build(BuildContext context) {
    Widget tab(Key key, String text, int? i, bool mark) => ChoiceChip(key: key, showCheckmark: false,
      label: Text(text, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      avatar: mark ? const Icon(Icons.edit, size: 16) : null,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      selected: choices.at == i, onSelected: (_) => onPick(i));
    return Wrap(spacing: 8, runSpacing: 6, children: [
      for (var i = 0; i < choices.units.length; i++) tab(ValueKey('unit-$i'), '${i + 1}.', i, choices.units[i].changed),
      tab(const ValueKey('unit-all'), 'Hepsi', null, false),
    ]);
  }
}

/// Half a portion and a discount on this product only.
class PriceOptions extends StatelessWidget {
  const PriceOptions({super.key, required this.half, required this.cut, required this.onHalf, required this.onCut,
    this.allowHalf = true, this.allowCut = true, this.id = '', this.label = 'Ürün indirimi'});
  final String label;
  final bool half, allowHalf, allowCut;
  final int cut;
  final ValueChanged<bool> onHalf;
  final ValueChanged<int> onCut;
  final String id;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    if (allowHalf) FilterChip(key: ValueKey('half$id'), label: const Text('$halfPortion · yarı fiyat'),
      labelStyle: const TextStyle(fontWeight: FontWeight.w700), selected: half, onSelected: onHalf),
    if (allowCut) ...[
      Padding(padding: const EdgeInsets.only(top: 6, bottom: 6),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final p in {...productCuts, if (cut > 0) cut}) ChoiceChip(key: ValueKey('cut$id-$p'), label: Text('%$p'), showCheckmark: false,
          labelStyle: const TextStyle(fontWeight: FontWeight.w600), selected: cut == p, onSelected: (on) => onCut(on ? p : 0)),
      ]),
    ],
  ]);
}

/// Kampanya: one section for every product in the menu, then the whole menu.
/// Returns the lines that replace [line], or null.
Future<List<CartEntry>?> editMenuLine(BuildContext context, CartEntry line, {required bool allowCut}) {
  final each = line.qty > 1 && line.qty <= UnitChoices.maxPieces;
  final m = MenuChoices(each ? line.qty : 1, line.parts.length, (p) => p == 0
      ? UnitChoice.ofLine(note: line.note, removed: line.removed, wrap: false)
      : UnitChoice.ofLine(note: '${line.parts[p - 1]['note']}', removed: (line.parts[p - 1]['removed'] as List).cast<String>(),
          wrap: isWrap(line.parts[p - 1]['name'])));
  CartEntry entry(int qty, List<UnitChoice> c) => CartEntry(line.product, qty: qty, note: c[0].fullNote, removed: c[0].allRemoved,
    parts: [for (var i = 0; i < line.parts.length; i++) {...line.parts[i], 'note': c[i + 1].fullNote, 'removed': c[i + 1].allRemoved}]);
  return showModalBottomSheet<List<CartEntry>>(context: context, isScrollControlled: true, useSafeArea: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, redraw) {
      final nc = ctx.nohut;
      Widget section(int p) {
        final c = m.shown[p], part = p == 0 ? null : line.parts[p - 1], text = part == null ? '' : dishText(part['description']);
        return Container(key: ValueKey('menu-part-$p'), margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: nc.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: nc.outline)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(part == null ? 'Tüm menü' : '$p. ${part['name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            if (text.isNotEmpty) Text(text, style: TextStyle(color: nc.muted, fontSize: 13)),
            if (part != null && isWrap(part['name'])) WrapOptions(id: '-$p', removed: c.removed, spice: c.spice,
              onSpice: (s) => redraw(() => c.spice = s),
              onRemoved: (r, on) => redraw(() => on ? c.removed.add(r) : c.removed.remove(r)))
            else if (part != null) TextFormField(key: ValueKey('part-removed-${m.at}-$p'), initialValue: [...c.removed, if (c.other.isNotEmpty) c.other].join(', '),
              onChanged: (v) { c.removed.clear(); c.other = v; }, decoration: const InputDecoration(labelText: 'Çıkarılacak (virgülle)')),
            if (allowCut) PriceOptions(id: '-$p', label: p == 0 ? 'Menü indirimi' : 'Ürün indirimi', allowHalf: false, half: false, cut: c.cut, onHalf: (_) {}, onCut: (v) => redraw(() => c.cut = v)),
            const SizedBox(height: 8),
            TextFormField(key: ValueKey('part-note-${m.at}-$p'), initialValue: c.note, maxLength: 400, onChanged: (v) => c.note = v,
              decoration: InputDecoration(labelText: part == null ? 'Menü notu' : '${part['name']} notu', counterText: '')),
          ]));
      }
      final total = m.menus.fold(0, (n, c) => n + entry(1, c).unitCents) * (each ? 1 : line.qty);
      return Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(ctx).bottom + 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(line.qty > 1 ? '${line.name} · ${line.qty} adet' : line.name, textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 24)),
          const SizedBox(height: 10),
          if (each) Padding(padding: const EdgeInsets.only(bottom: 10), child: Wrap(spacing: 8, runSpacing: 6, children: [
            for (var i = 0; i < m.menus.length; i++) ChoiceChip(key: ValueKey('unit-$i'), showCheckmark: false,
              label: Text('${i + 1}. menü', style: const TextStyle(fontWeight: FontWeight.w800)),
              avatar: m.menus[i].any((c) => c.changed) ? const Icon(Icons.edit, size: 16) : null,
              selected: m.at == i, onSelected: (_) => redraw(() => m.at = i)),
          ])),
          Flexible(child: SingleChildScrollView(child: Column(children: [
            for (var p = 1; p <= line.parts.length; p++) section(p), section(0)]))),
          const SizedBox(height: 10),
          FilledButton(key: const ValueKey('edit-save'), onPressed: () => Navigator.pop(ctx,
              each ? [for (final g in m.groups) entry(g.qty, g.choices)] : [entry(line.qty, m.shown)]),
            child: Text('Kaydet · ${money(total)}')),
        ]));
    }));
}
