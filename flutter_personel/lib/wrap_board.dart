/// Every Dürüm of the cart on one page (owner 2026-12-24: with six different
/// wraps, leaving something out of each one was hard): one tap on the name of
/// an ingredient under the wrap it belongs to, no opening and closing.
library;

import 'package:nohut_core/dish_options.dart';

import 'models.dart';
import 'style.dart';
import 'tr.dart';
import 'week_look.dart' show fitText, weekGold;

bool _editable(CartEntry e) => e.parts.isEmpty ? isWrap(e.name, e.product['category']) : e.partsEditable && e.parts.any((p) => isWrap(p['name']));

/// How many Dürüm the cart holds, those of a campaign included.
int wrapsIn(List<CartEntry> cart) => cart.where(_editable).fold(0, (n, e) => n + e.qty * (e.parts.isEmpty ? 1 : e.parts.where((p) => isWrap(p['name'])).length));

/// Returns the new cart, or null.
Future<List<CartEntry>?> openWrapBoard(BuildContext context, List<CartEntry> cart) {
  final lines = {for (final e in cart) if (_editable(e)) e: WrapBoardLine(e.qty, [
    (name: e.name, note: e.note, removed: e.removed, wrap: e.parts.isEmpty),
    for (final p in e.parts) (name: '${p['name']}', note: '${p['note']}', removed: (p['removed'] as List).cast<String>(), wrap: isWrap(p['name'])),
  ])};
  return Navigator.of(context).push<List<CartEntry>>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => _WrapBoardPage(
    pieces: [for (final l in lines.values) ...l.pieces],
    result: () => [for (final e in cart) if (lines[e] case final l?) for (final g in l.groups) CartEntry(e.product, qty: g.qty, note: g.choices[0].fullNote,
        removed: g.choices[0].allRemoved, parts: [for (var i = 0; i < e.parts.length; i++) {...e.parts[i], 'note': g.choices[i + 1].fullNote, 'removed': g.choices[i + 1].allRemoved}])
      else e])));
}

class _WrapBoardPage extends StatefulWidget {
  const _WrapBoardPage({required this.pieces, required this.result});
  final List<WrapPiece> pieces;
  final List<CartEntry> Function() result;
  @override
  State<_WrapBoardPage> createState() => _WrapBoardPageState();
}

class _WrapBoardPageState extends State<_WrapBoardPage> {
  List<WrapPiece> get pieces => widget.pieces;

  /// Seven ingredients and the heat, as buttons of one size.
  Widget _buttons(String id, List<UnitChoice> of, {bool dark = false}) {
    final nc = context.nohut;
    Widget cell(Key key, String text, bool on, Color tone, VoidCallback tap, {bool heat = false}) => Material(
      color: on ? tone.withValues(alpha: dark ? 1 : .14) : dark ? Colors.white.withValues(alpha: .1) : nc.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: BorderSide(color: on ? tone : dark ? Colors.white24 : nc.outline, width: on ? 1.6 : 1)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(key: key, onTap: () => setState(tap), child: Semantics(button: true, selected: on, child: Container(height: 44, alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 5), child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (heat) Icon(Icons.local_fire_department_outlined, size: 17, color: dark ? Colors.white : on ? tone : nc.muted),
          fitText(text, TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: dark ? Colors.white : on ? tone : nc.ink,
              decoration: on && !heat ? TextDecoration.lineThrough : null, decorationThickness: 2, decorationColor: dark ? Colors.white : tone)),
        ]))))));
    final spice = of.every((c) => c.spice == of.first.spice) ? of.first.spice : null;
    final cells = [
      for (final r in wrapRemovals) () {
        final on = of.every((c) => c.removed.contains(r));
        return cell(ValueKey('board-$id-$r'), wrapRemovalShort[r] ?? r, on, nc.danger, () {
          for (final c in of) { on ? c.removed.remove(r) : c.removed.add(r); }
        });
      }(),
      cell(ValueKey('board-$id-heat'), spice ?? 'Acı', spice != null, dark ? const Color(0xffa5722a) : nc.warning, () {
        final next = nextSpice(spice);
        for (final c in of) { c.spice = next; }
      }, heat: true),
    ];
    return LayoutBuilder(builder: (context, box) {
      final across = box.maxWidth >= 620 ? 8 : 4;
      return Column(children: [for (var i = 0; i < cells.length; i += across) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 7), child: Row(children: [
        for (var k = i; k < i + across; k++) ...[if (k > i) const SizedBox(width: 7), Expanded(child: cells[k])]]))]);
    });
  }

  Widget _piece(int i) {
    final nc = context.nohut, p = pieces[i], extra = p.choice.allRemoved.where((r) => !wrapRemovals.contains(r)).toList();
    return Card(key: ValueKey('board-piece-$i'), margin: const EdgeInsets.only(top: 10), child: Padding(padding: const EdgeInsets.fromLTRB(12, 9, 12, 12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: 40, child: Row(children: [
          Container(width: 28, height: 28, alignment: Alignment.center, decoration: BoxDecoration(color: nc.brandPanel, shape: BoxShape.circle),
              child: Text('${i + 1}', style: const TextStyle(color: weekGold, fontWeight: FontWeight.w800))),
          const SizedBox(width: 10),
          Expanded(child: Text(p.times > 1 ? '${p.times} × ${p.name}' : p.name, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          if (i > 0) TextButton.icon(key: ValueKey('board-copy-$i'), onPressed: () => setState(() => copyWrap(pieces[i - 1].choice, p.choice)),
              icon: const Icon(Icons.arrow_upward, size: 17), label: const Text('Üstteki gibi')),
        ])),
        const SizedBox(height: 4),
        _buttons('$i', [p.choice]),
        if (extra.isNotEmpty || p.choice.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 7), child: Text(
            '${[if (extra.isNotEmpty) '${tr('Çıkar')}: ${extra.join(', ')}', if (p.choice.note.isNotEmpty) p.choice.note].join(' · ')}¦', style: TextStyle(fontSize: 13, color: nc.muted))),
      ])));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Dürümler')),
    bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: FilledButton.icon(
      key: const ValueKey('board-save'), onPressed: () => Navigator.pop(context, widget.result()), icon: const Icon(Icons.check), label: const Text('Kaydet')))),
    body: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 16), child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(padding: const EdgeInsets.fromLTRB(12, 11, 12, 12), decoration: BoxDecoration(color: context.nohut.brandPanel, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Row(children: [
              Text('Hepsi', style: TextStyle(color: weekGold, fontWeight: FontWeight.w800, fontSize: 16)), SizedBox(width: 12),
              Expanded(child: Text('Çıkarmak için dokunun', textAlign: TextAlign.end, style: TextStyle(color: Colors.white70, fontSize: 13))),
            ]),
            const SizedBox(height: 9),
            _buttons('all', [for (final p in pieces) p.choice], dark: true),
          ])),
        for (var i = 0; i < pieces.length; i++) _piece(i),
      ])))));
}
