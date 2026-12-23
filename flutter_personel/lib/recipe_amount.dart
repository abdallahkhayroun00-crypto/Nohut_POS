/// The amount of an ingredient, chosen by taps (owner 2026-12-24): a number
/// with its fraction and a spoon, a piece or a weight, or just "biraz" and
/// "göz kararı". It is stored as one Turkish text ("1½ çay kaşığı"), so older
/// phones and recipes typed by hand keep working.
library;

import 'package:flutter/services.dart';

import 'recipe_words.dart';
import 'tr.dart';
import 'style.dart';

/// Measures, as they are written after the number.
const _units = <(String, List<String>)>[
  ('Kaşık', ['çay kaşığı', 'tatlı kaşığı', 'büyük kaşık']),
  ('Ölçü', ['adet', 'diş', 'demet', 'avuç', 'kepçe', 'çay bardağı', 'su bardağı', 'g', 'kg', 'ml', 'litre']),
];
/// These stand alone, without a number.
const _free = ['biraz', 'bir tutam', 'orta', 'bol', 'göz kararı'];
const _known = ['çay kaşığı', 'tatlı kaşığı', 'büyük kaşık', 'adet', 'diş', 'demet', 'avuç', 'kepçe', 'çay bardağı', 'su bardağı', 'g', 'kg', 'ml', 'litre', ..._free];
const _same = {'yemk kaşığı': 'büyük kaşık', 'yemek kaşığı': 'büyük kaşık', 'tane': 'adet', 'gr': 'g', 'gram': 'g', 'kilo': 'kg', 'lt': 'litre', 'l': 'litre'};
const _fractions = ['1/5', '¼', '1/3', '½', '2/3', '¾'];
const _signs = {'1/2': '½', '1/4': '¼', '3/4': '¾'};
const _decimals = {'5': '½', '50': '½', '25': '¼', '75': '¾'};

class RecipeAmount {
  const RecipeAmount({this.whole = '', this.fraction = '', this.unit = ''});
  final String whole, fraction;
  /// One of [_known], or what somebody typed.
  final String unit;

  static final _number = RegExp(r'^(?:(\d+(?:-\d+)?)(?:[.,](\d+))?(?:\s*([½¼¾])|\s+(\d/\d))?|([½¼¾])|(\d/\d))(?=\s|$|[A-Za-zÇĞİÖŞÜçğıöşü])');

  factory RecipeAmount.of(String text) {
    final t = text.trim(), m = _number.firstMatch(t);
    if (m == null) {
      final half = RegExp(r'^yarım\s+', caseSensitive: false).firstMatch(t);
      return half == null ? RecipeAmount(unit: _unit(t)) : RecipeAmount(fraction: '½', unit: _unit(t.substring(half.end)));
    }
    var whole = m[1] ?? '', fraction = m[3] ?? m[4] ?? m[5] ?? m[6] ?? '';
    if (m[2] != null) {
      final f = fraction.isEmpty ? _decimals[m[2]] : null;
      f == null ? whole = '$whole,${m[2]}' : fraction = f;
    }
    fraction = _signs[fraction] ?? fraction;
    if (whole == '0' && fraction.isNotEmpty) whole = '';
    return RecipeAmount(whole: whole, fraction: fraction, unit: _unit(t.substring(m.end).trim()));
  }

  static String _unit(String s) {
    final low = s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();
    final u = _same[low] ?? low;
    return _known.contains(u) ? u : s;
  }

  String get number => whole.isEmpty ? fraction : fraction.isEmpty ? whole : fraction.length == 1 ? '$whole$fraction' : '$whole $fraction';
  /// What is saved.
  String get text => [number, unit].where((s) => s.isNotEmpty).join(' ');
  /// The measure in the person's language; typed words stay as they are.
  String get unitLabel => _known.contains(unit) ? tr(unit) : recipeWord(unit).replaceAll('¦', '|');
}

/// Number big, measure small beside it.
class RecipeAmountText extends StatelessWidget {
  const RecipeAmountText(this.text, {super.key, this.color, this.size = 19});
  final String text;
  final Color? color;
  final double size;
  @override
  Widget build(BuildContext context) {
    final a = RecipeAmount.of(text), c = color ?? context.nohut.heading;
    return Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 5, children: [
      if (a.number.isNotEmpty) Text('${a.number}¦', textDirection: TextDirection.ltr,
          style: TextStyle(fontSize: size, height: 1.15, fontWeight: FontWeight.w800, color: c)),
      if (a.unit.isNotEmpty) Text('${a.unitLabel}¦', textAlign: TextAlign.center,
          style: TextStyle(fontSize: size * .74, height: 1.15, fontWeight: FontWeight.w700, color: c)),
    ]);
  }
}

/// The chosen amount ('' = none), or null when closed without choosing.
Future<String?> pickRecipeAmount(BuildContext context, {required String ingredient, required String amount}) =>
    showModalBottomSheet<String>(context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: false, clipBehavior: Clip.antiAlias,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => _AmountSheet(ingredient: ingredient, amount: amount));

class _AmountSheet extends StatefulWidget {
  const _AmountSheet({required this.ingredient, required this.amount});
  final String ingredient, amount;
  @override
  State<_AmountSheet> createState() => _AmountSheetState();
}

class _AmountSheetState extends State<_AmountSheet> {
  late final RecipeAmount _was = RecipeAmount.of(widget.amount);
  late final whole = TextEditingController(text: _was.whole);
  late final other = TextEditingController(text: _known.contains(_was.unit) ? '' : _was.unit);
  late String fraction = _was.fraction, unit = _was.unit;

  @override
  void dispose() { whole.dispose(); other.dispose(); super.dispose(); }

  RecipeAmount get now => RecipeAmount(whole: whole.text.trim() == '0' ? '' : whole.text.trim(), fraction: fraction, unit: unit);
  int get _n => int.tryParse(whole.text.split(RegExp('[,-]')).first) ?? 0;

  void _counted() { if (_free.contains(unit)) unit = ''; }

  void _whole(int n) => setState(() {
    whole.text = n <= 0 ? '' : '$n';
    _counted();
  });

  void _fraction(String f) => setState(() {
    fraction = fraction == f ? '' : f;
    if (whole.text.contains(RegExp('[,-]'))) whole.text = _n == 0 ? '' : '$_n';
    _counted();
  });

  void _pick(String u) => setState(() {
    unit = unit == u ? '' : u;
    other.clear();
    if (_free.contains(unit)) { whole.clear(); fraction = ''; }
    else if (unit.isNotEmpty && now.number.isEmpty) { whole.text = '1'; }
  });

  Widget _chip(String key, String label, bool on, VoidCallback tap, {bool number = false}) {
    final nc = context.nohut;
    return Material(
      color: on ? nc.brandPanel : nc.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: on ? NohutStyle.gold : nc.outline, width: on ? 2 : 1)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(key: ValueKey(key), onTap: tap, child: Semantics(selected: on, button: true, child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 50, minHeight: 46),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10), child: Center(widthFactor: 1, heightFactor: 1,
          child: Text(label, textDirection: number ? TextDirection.ltr : null,
            style: TextStyle(fontSize: number ? 19 : 16, fontWeight: FontWeight.w800, color: on ? Colors.white : nc.ink))))))));
  }

  Widget _title(String s) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(s, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: context.nohut.heading)));

  Widget _step(String key, IconData icon, String tip, VoidCallback? tap) => IconButton(key: ValueKey(key), tooltip: tip, onPressed: tap,
    iconSize: 28, style: FilledButton.styleFrom(padding: EdgeInsets.zero, backgroundColor: NohutStyle.gold, foregroundColor: Colors.white,
      disabledBackgroundColor: Colors.white12, disabledForegroundColor: Colors.white38, fixedSize: const Size(52, 52)), icon: Icon(icon));

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut, a = now;
    final fractions = [..._fractions, if (_was.fraction.isNotEmpty && !_fractions.contains(_was.fraction)) _was.fraction];
    return Padding(padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom), child: Column(mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          decoration: BoxDecoration(color: nc.brandPanel, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(children: [
            Container(width: 38, height: 4, margin: const EdgeInsets.only(bottom: 10), decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(2))),
            Text(widget.ingredient.isEmpty ? 'Miktar' : '${recipeWord(widget.ingredient).replaceAll('¦', '|')}¦', textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xffe2c47e), fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Row(children: [
              _step('amount-minus', Icons.remove, 'Azalt', _n > 0 ? () => _whole(_n - 1) : null),
              Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: a.text.isEmpty
                ? const Text('Seçilmedi', key: ValueKey('amount-now'), textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontSize: 20, fontWeight: FontWeight.w700))
                : RecipeAmountText(a.text, key: const ValueKey('amount-now'), color: Colors.white, size: 34))),
              _step('amount-plus', Icons.add, 'Artır', _n < 9999 ? () => _whole(_n + 1) : null),
            ]),
          ])),
        Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title('Sayı'),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final n in const [1, 2, 3, 4, 5, 10]) _chip('amount-n-$n', '$n', whole.text == '$n', () => _whole(whole.text == '$n' ? 0 : n), number: true),
            SizedBox(width: 118, child: TextField(key: const ValueKey('amount-whole'), controller: whole, maxLength: 6,
              keyboardType: const TextInputType.numberWithOptions(decimal: true), textDirection: TextDirection.ltr, textAlign: TextAlign.center,
              inputFormatters: [TextInputFormatter.withFunction((was, v) {
                final t = v.text.replaceAll('.', ',');
                return RegExp(r'^(\d+([,-]\d*)?)?$').hasMatch(t) ? v.copyWith(text: t) : was;
              })],
              onChanged: (_) => setState(_counted),
              decoration: const InputDecoration(labelText: 'Başka sayı', counterText: '', isDense: true))),
          ]),
          _title('Kesir'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final f in fractions) _chip('amount-f-$f', f, fraction == f, () => _fraction(f), number: true)]),
          for (final (title, list) in _units) ...[
            _title(title),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final u in list) _chip('amount-u-$u', u, unit == u, () => _pick(u))]),
          ],
          _title('Sayısız'),
          Wrap(spacing: 8, runSpacing: 8, children: [for (final u in _free) _chip('amount-u-$u', u, unit == u, () => _pick(u))]),
          const SizedBox(height: 16),
          TextField(key: const ValueKey('amount-other'), controller: other, maxLength: 40,
            onChanged: (v) => setState(() => unit = v.trim()),
            decoration: const InputDecoration(labelText: 'Başka ölçü yazın', counterText: '')),
        ]))),
        SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Row(children: [
          OutlinedButton(key: const ValueKey('amount-none'), onPressed: () => Navigator.pop(context, ''), child: const Text('Miktarsız')),
          const SizedBox(width: 10),
          Expanded(child: FilledButton.icon(key: const ValueKey('amount-ok'), onPressed: () => Navigator.pop(context, RecipeAmount.of(now.text).text),
              icon: const Icon(Icons.check), label: const Text('Tamam'))),
        ]))),
      ]));
  }
}
