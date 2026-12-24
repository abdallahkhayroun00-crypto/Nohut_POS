/// Every Dürüm of the cart in one window (owner 2026-12-24: with six different
/// wraps, leaving something out of each one was hard): one row per wrap, one
/// click on the ingredient. The phones have the same page.
import 'package:flutter/material.dart';
import 'package:nohut_core/dish_options.dart';

import 'brand.dart';
import 'campaign_menu.dart';
import 'pos_logic.dart';
import 'product_customization.dart' show applyLineCustomization;

List<Json> _parts(Json l) => asMaps(l['components']);
bool _editable(Json l) => _parts(l).isEmpty ? isWrap(l['name'], l['category']) : _parts(l).any((p) => isWrap(p['name']));

/// How many Dürüm the cart holds, those of a campaign included.
int wrapsIn(List<Json> cart) => cart.where(_editable).fold(0, (n, l) =>
    n + (l['qty'] as int? ?? 1) * (_parts(l).isEmpty ? 1 : _parts(l).where((p) => isWrap(p['name'])).length));

/// The lines that replace each line of [cart] (by its place), or null.
Future<Map<int, List<Json>>?> openWrapBoard(BuildContext context, List<Json> cart) {
  ({String name, String note, List<String> removed, bool wrap}) part(Json l, bool wrap) =>
      (name: '${l['name']}', note: '${l['note'] ?? ''}', removed: (l['removed'] as List? ?? []).cast<String>(), wrap: wrap);
  final lines = {for (final (i, l) in cart.indexed) if (_editable(l)) i: WrapBoardLine(l['qty'] as int? ?? 1,
      [part(l, _parts(l).isEmpty), for (final p in _parts(l)) part(p, isWrap(p['name']))])};
  return showDialog<Map<int, List<Json>>>(context: context, builder: (_) => _WrapBoard(
    pieces: [for (final l in lines.values) ...l.pieces],
    result: () => {for (final MapEntry(key: i, value: b) in lines.entries) i: [for (final g in b.groups) () {
      final old = cart[i], l = copyJson(old)..['qty'] = g.qty, parts = _parts(old);
      if (parts.isNotEmpty) l['components'] = mergeCampaignComponents(parts, [
        for (var k = 0; k < parts.length; k++) {...parts[k], 'note': g.choices[k + 1].fullNote, 'removed': g.choices[k + 1].allRemoved}]);
      // Leaving something out costs the same: a price difference stays.
      applyLineCustomization(l, old['adjustmentCents'] as int? ?? 0, g.choices[0].fullNote, g.choices[0].allRemoved);
      return l;
    }()]}));
}

class _WrapBoard extends StatefulWidget {
  const _WrapBoard({required this.pieces, required this.result});
  final List<WrapPiece> pieces;
  final Map<int, List<Json>> Function() result;
  @override
  State<_WrapBoard> createState() => _WrapBoardState();
}

class _WrapBoardState extends State<_WrapBoard> {
  List<WrapPiece> get pieces => widget.pieces;
  String? error;

  Widget _buttons(String id, List<UnitChoice> of, {bool dark = false}) {
    Widget cell(Key key, String text, bool on, Color tone, VoidCallback tap, {bool heat = false}) => Expanded(child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3), child: Material(
        color: on ? (dark ? tone : tone.withValues(alpha: .13)) : dark ? Colors.white.withValues(alpha: .1) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: on ? tone : dark ? Colors.white24 : NohutBrand.line, width: on ? 1.6 : 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(key: key, onTap: () => setState(tap), child: Container(height: 46, alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 4),
          child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (heat) Icon(Icons.local_fire_department_outlined, size: 18, color: dark ? Colors.white : on ? tone : NohutBrand.muted),
            Text(text, maxLines: 1, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: dark ? Colors.white : on ? tone : NohutBrand.ink,
                decoration: on && !heat ? TextDecoration.lineThrough : null, decorationThickness: 2, decorationColor: dark ? Colors.white : tone)),
          ])))))));
    final spice = of.every((c) => c.spice == of.first.spice) ? of.first.spice : null;
    return Row(children: [
      for (final r in wrapRemovals) () {
        final on = of.every((c) => c.removed.contains(r));
        return cell(ValueKey('board-$id-$r'), wrapRemovalShort[r] ?? r, on, NohutBrand.danger, () {
          for (final c in of) { on ? c.removed.remove(r) : c.removed.add(r); }
        });
      }(),
      cell(ValueKey('board-$id-heat'), spice ?? 'Acı', spice != null, const Color(0xffa5722a), () {
        final next = nextSpice(spice);
        for (final c in of) { c.spice = next; }
      }, heat: true),
    ]);
  }

  Widget _row(int i) {
    final p = pieces[i], extra = p.choice.allRemoved.where((r) => !wrapRemovals.contains(r)).toList();
    return Container(key: ValueKey('board-piece-$i'), margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.fromLTRB(12, 8, 9, 10),
      decoration: BoxDecoration(color: NohutBrand.fill, borderRadius: BorderRadius.circular(14), border: Border.all(color: NohutBrand.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: 36, child: Row(children: [
          CircleAvatar(radius: 14, backgroundColor: NohutBrand.green, child: Text('${i + 1}', style: const TextStyle(color: NohutBrand.gold, fontSize: 14, fontWeight: FontWeight.w800))),
          const SizedBox(width: 10),
          Expanded(child: Text(p.times > 1 ? '${p.times} × ${p.name}' : p.name, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          if (i > 0) TextButton.icon(key: ValueKey('board-copy-$i'), onPressed: () => setState(() => copyWrap(pieces[i - 1].choice, p.choice)),
              icon: const Icon(Icons.arrow_upward, size: 17), label: const Text('Üstteki gibi')),
        ])),
        const SizedBox(height: 4),
        _buttons('$i', [p.choice]),
        if (extra.isNotEmpty || p.choice.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6, left: 4), child: Text(
            [if (extra.isNotEmpty) 'Çıkar: ${extra.join(', ')}', if (p.choice.note.isNotEmpty) p.choice.note].join(' · '), style: const TextStyle(fontSize: 13, color: NohutBrand.muted))),
      ]));
  }

  void _save() {
    try {
      Navigator.pop(context, widget.result());
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Dürümler · ${pieces.fold(0, (n, p) => n + p.times)} adet'),
    content: SizedBox(width: 860, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(padding: const EdgeInsets.fromLTRB(12, 10, 9, 11), decoration: BoxDecoration(color: NohutBrand.green, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Row(children: [
            Text('Hepsi', style: TextStyle(color: NohutBrand.gold, fontWeight: FontWeight.w800, fontSize: 16)), Spacer(),
            Text('Çıkarmak için dokunun', style: TextStyle(color: Colors.white70, fontSize: 13)),
          ]),
          const SizedBox(height: 8),
          _buttons('all', [for (final p in pieces) p.choice], dark: true),
        ])),
      Flexible(child: SingleChildScrollView(child: Column(children: [for (var i = 0; i < pieces.length; i++) _row(i)]))),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: const TextStyle(color: NohutBrand.danger))),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
      FilledButton(key: const ValueKey('board-save'), onPressed: _save, child: const Text('Kaydet')),
    ],
  );
}
