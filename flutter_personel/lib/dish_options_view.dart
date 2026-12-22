import 'package:flutter/material.dart';
import 'package:nohut_core/dish_options.dart';

import 'style.dart';

/// "Çıkar" and "Acı" as buttons for a Dürüm.
class WrapOptions extends StatelessWidget {
  const WrapOptions({super.key, required this.removed, required this.spice, required this.onSpice, required this.onRemoved});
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
        for (final r in {...wrapRemovals, ...removed}) FilterChip(key: ValueKey('remove-$r'), label: Text(r), selected: removed.contains(r),
          showCheckmark: false, avatar: removed.contains(r) ? Icon(Icons.close, size: 17, color: context.nohut.danger) : null,
          labelStyle: TextStyle(fontWeight: FontWeight.w600, decoration: removed.contains(r) ? TextDecoration.lineThrough : null),
          onSelected: (on) => onRemoved(r, on)),
      ]),
      title('Acı'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final s in spiceLevels) ChoiceChip(key: ValueKey('spice-$s'), label: Text(s), selected: spice == s, showCheckmark: false,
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
    bool changed(UnitChoice u) => u.allRemoved.isNotEmpty || u.fullNote.isNotEmpty;
    Widget tab(Key key, String text, int? i, bool mark) => ChoiceChip(key: key, showCheckmark: false,
      label: Text(text, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      avatar: mark ? const Icon(Icons.edit, size: 16) : null,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      selected: choices.at == i, onSelected: (_) => onPick(i));
    return Wrap(spacing: 8, runSpacing: 6, children: [
      for (var i = 0; i < choices.units.length; i++) tab(ValueKey('unit-$i'), '${i + 1}.', i, changed(choices.units[i])),
      tab(const ValueKey('unit-all'), 'Hepsi', null, false),
    ]);
  }
}
