import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import 'brand.dart';

/// "Defter" (account book) layout language for the owner's money and
/// feedback pages: white paper sheets on the cream page, hairline rules
/// instead of nested cards, small-caps kickers, tabular figures and text
/// tabs. Same Nohut colours and type; no gradients, no icon tiles, no pills.
abstract final class Ledger {
  static const paper = Colors.white;
  static const rule = Color(0xffE0DBCD);
  static const ruleSoft = Color(0xffEEEBE2);
  static const ink = NohutBrand.ink;
  static const muted = NohutBrand.muted;
  static const kicker = Color(0xff8C7443);
  static const debit = NohutBrand.danger;
  static const credit = NohutBrand.success;
  static const amber = NohutBrand.warning;
  static const wash = Color(0xffF4F1E8);

  static const tabular = [FontFeature.tabularFigures()];

  static TextStyle figure(double size,
          {Color color = ink, FontWeight weight = FontWeight.w700}) =>
      TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: size,
          fontWeight: weight, color: color, height: 1.1,
          fontFeatures: tabular);

  static const caps = TextStyle(fontFamily: NohutBrand.bodyFont,
      fontSize: 11, letterSpacing: 1.3, fontWeight: FontWeight.w700,
      color: kicker);

  static const body = TextStyle(fontFamily: NohutBrand.bodyFont,
      fontSize: 14, color: ink, height: 1.4);

  static const small = TextStyle(fontFamily: NohutBrand.bodyFont,
      fontSize: 12.5, color: muted, height: 1.35);

  static TextStyle title(double size) => TextStyle(
      fontFamily: NohutBrand.headingFont, fontSize: size,
      color: NohutBrand.green, height: 1.15);
}

/// Upper case the Turkish way (i → İ, ı → I); Dart alone writes "VARDIYA".
String trUpper(String text) =>
    text.replaceAll('i', 'İ').replaceAll('ı', 'I').toUpperCase();

/// One sheet of paper. The only container the pages use.
class LedgerSheet extends StatelessWidget {
  const LedgerSheet({super.key, required this.child,
      this.padding = const EdgeInsets.fromLTRB(22, 18, 22, 18)});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: Ledger.paper,
      borderRadius: BorderRadius.circular(NohutBrand.radius),
      border: Border.all(color: NohutBrand.line),
    ),
    child: child,
  );
}

/// Kicker + serif title + optional actions, closed by a double rule.
class LedgerHead extends StatelessWidget {
  const LedgerHead({super.key, this.kicker, required this.title,
      this.subtitle, this.trailing, this.size = 22, this.rule = true});
  final String? kicker;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final double size;
  final bool rule;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (kicker != null) ...[
              Text(trUpper(kicker!), style: Ledger.caps),
              const SizedBox(height: 4),
            ],
            Text(title, style: Ledger.title(size)),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: Ledger.small),
            ],
          ],
        )),
        if (trailing != null) ...[const SizedBox(width: 12), trailing!],
      ]),
      if (rule) ...[
        const SizedBox(height: 12),
        const LedgerDoubleRule(),
      ],
    ],
  );
}

class LedgerDoubleRule extends StatelessWidget {
  const LedgerDoubleRule({super.key, this.color = Ledger.ink});
  final Color color;
  @override
  Widget build(BuildContext context) => Column(children: [
    Container(height: 2, color: color),
    const SizedBox(height: 2),
    Container(height: 1, color: color),
  ]);
}

class LedgerRule extends StatelessWidget {
  const LedgerRule({super.key, this.color = Ledger.rule, this.indent = 0});
  final Color color;
  final double indent;
  @override
  Widget build(BuildContext context) => Container(
    height: 1, margin: EdgeInsets.only(left: indent), color: color);
}

/// Book-style text tabs on a hairline; the open tab is underlined.
class LedgerTabs extends StatelessWidget {
  const LedgerTabs({super.key, required this.tabs, required this.selected,
      required this.onSelect, this.keyPrefix = 'ledger-tab-', this.counts,
      this.icons});
  final List<String> tabs;
  final String selected;
  final ValueChanged<String> onSelect;
  final String keyPrefix;
  final Map<String, String>? counts;
  final Map<String, IconData>? icons;

  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: Ledger.rule))),
    child: Wrap(
      spacing: 26,
      children: [
        for (final tab in tabs)
          InkWell(
            key: ValueKey('$keyPrefix$tab'),
            onTap: () => onSelect(tab),
            child: Container(
              padding: const EdgeInsets.fromLTRB(0, 10, 0, 9),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(
                color: tab == selected ? NohutBrand.green : Colors.transparent,
                width: 3))),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icons?[tab] case final icon?) Padding(padding: const EdgeInsets.only(right: 7),
                  child: Icon(icon, size: 18, color: tab == selected ? NohutBrand.green : Ledger.muted)),
                Flexible(child: Text(tab, style: TextStyle(
                  fontFamily: NohutBrand.bodyFont, fontSize: 14.5,
                  fontWeight: tab == selected ? FontWeight.w700 : FontWeight.w400,
                  color: tab == selected ? NohutBrand.green : Ledger.muted))),
                if (counts?[tab] case final count?) Padding(padding: const EdgeInsets.only(left: 7),
                  child: Text(count, style: const TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 14.5,
                    color: Ledger.kicker, fontWeight: FontWeight.w700, fontFeatures: Ledger.tabular))),
              ]),
            ),
          ),
      ],
    ),
  );
}

class LedgerFigure {
  const LedgerFigure(this.label, this.value, {this.foot, this.color,
      this.emphasis = false});
  final String label, value;
  final String? foot;
  final Color? color;
  final bool emphasis;
}

/// A strip of figures separated by vertical rules. Wraps to two rows on
/// narrow windows instead of squeezing the numbers.
class LedgerFigures extends StatelessWidget {
  const LedgerFigures(this.items, {super.key, this.minWidth = 190});
  final List<LedgerFigure> items;
  final double minWidth;

  Widget _cell(LedgerFigure f, {required bool first}) => Container(
    padding: EdgeInsets.fromLTRB(first ? 0 : 18, 2, 12, 2),
    decoration: BoxDecoration(border: first ? null : const Border(
      left: BorderSide(color: Ledger.rule))),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(trUpper(f.label), style: Ledger.caps,
          maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(f.value, style: Ledger.figure(f.emphasis ? 30 : 26,
            color: f.color ?? Ledger.ink)),
        ),
        if (f.foot != null) ...[
          const SizedBox(height: 5),
          Text(f.foot!, style: Ledger.small, maxLines: 2,
            overflow: TextOverflow.ellipsis),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final perRow = (box.maxWidth / minWidth).floor().clamp(1, items.length);
    final rows = <List<LedgerFigure>>[];
    for (var i = 0; i < items.length; i += perRow) {
      rows.add(items.sublist(i, (i + perRow).clamp(0, items.length)));
    }
    final width = perRow == items.length ? items.length : perRow;
    return Column(children: [
      for (final (r, row) in rows.indexed) ...[
        if (r > 0) const Padding(padding: EdgeInsets.symmetric(vertical: 14),
          child: LedgerRule()),
        IntrinsicHeight(child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, f) in row.indexed)
              Expanded(child: _cell(f, first: i == 0)),
            for (var i = row.length; i < width; i++) const Spacer(),
          ],
        )),
      ],
    ]);
  });
}

/// One ledger line: label (and note) left, amount right, hairline below.
class LedgerLine extends StatelessWidget {
  const LedgerLine({super.key, required this.label, this.note, this.amount,
      this.amountColor, this.trailing, this.indent = 0, this.strong = false,
      this.share, this.rule = true, this.leading});
  final String label;
  final String? note;
  final String? amount;
  final Color? amountColor;
  final Widget? trailing;
  final Widget? leading;
  final double indent;
  final bool strong;
  final double? share;
  final bool rule;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.fromLTRB(indent, 10, 0, 10),
    decoration: BoxDecoration(border: rule ? const Border(
      bottom: BorderSide(color: Ledger.ruleSoft)) : null),
    child: Row(children: [
      if (leading != null) ...[leading!, const SizedBox(width: 12)],
      Expanded(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontFamily: NohutBrand.bodyFont,
            fontSize: 14.5, color: Ledger.ink,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w500)),
          if (note != null) ...[
            const SizedBox(height: 2),
            Text(note!, style: Ledger.small),
          ],
        ],
      )),
      if (share != null) ...[
        SizedBox(width: 120, child: LedgerBar(share!)),
        const SizedBox(width: 10),
        SizedBox(width: 42, child: Text('%${(share! * 100).round()}',
          textAlign: TextAlign.end,
          style: Ledger.figure(12.5, color: Ledger.muted,
            weight: FontWeight.w500))),
        const SizedBox(width: 18),
      ],
      if (amount != null)
        Text(amount!, style: Ledger.figure(strong ? 17 : 15.5,
          color: amountColor ?? Ledger.ink,
          weight: strong ? FontWeight.w700 : FontWeight.w600)),
      if (trailing != null) ...[const SizedBox(width: 12), Theme(
        data: Theme.of(context).copyWith(visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
        child: trailing!)],
    ]),
  );
}

/// Flat proportional bar (no rounding, no track glow).
class LedgerBar extends StatelessWidget {
  const LedgerBar(this.fraction, {super.key, this.color = NohutBrand.green,
      this.height = 5});
  final double fraction;
  final Color color;
  final double height;
  @override
  Widget build(BuildContext context) => Container(
    height: height,
    color: Ledger.ruleSoft,
    alignment: Alignment.centerLeft,
    child: FractionallySizedBox(
      widthFactor: fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0,
      child: Container(color: color)),
  );
}

/// A margin note: coloured rule on the left, no box.
class LedgerNote extends StatelessWidget {
  const LedgerNote(this.text, {super.key, this.color = Ledger.kicker,
      this.title});
  final String text;
  final String? title;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(12, 2, 0, 2),
    decoration: BoxDecoration(border: Border(
      left: BorderSide(color: color, width: 2))),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Text(title!, style: TextStyle(fontFamily: NohutBrand.bodyFont,
            fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
          const SizedBox(height: 2),
        ],
        Text(text, style: Ledger.small),
      ],
    ),
  );
}

/// Status as a small square marker and a word. No pills.
class LedgerStatus extends StatelessWidget {
  const LedgerStatus(this.label, this.color, {super.key});
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 7, height: 7, color: color),
      const SizedBox(width: 7),
      Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: TextStyle(fontFamily: NohutBrand.bodyFont,
          fontSize: 12.5, fontWeight: FontWeight.w700, color: color))),
    ],
  );
}

class LedgerColumn {
  const LedgerColumn(this.label, {this.flex = 2, this.end = false,
      this.width});
  final String label;
  final int flex;
  final bool end;
  final double? width;
}

/// Column-ruled table: caps header, hairline rows, optional total row.
class LedgerTable extends StatelessWidget {
  const LedgerTable({super.key, required this.columns, required this.rows,
      this.total, this.empty});
  final List<LedgerColumn> columns;
  final List<List<Widget>> rows;
  final List<Widget>? total;
  final String? empty;

  Widget _cells(List<Widget> cells, {EdgeInsets padding =
      const EdgeInsets.symmetric(vertical: 11)}) => Padding(
    padding: padding,
    child: Row(children: [
      for (final (i, c) in columns.indexed)
        if (c.width != null)
          SizedBox(width: c.width, child: Align(
            alignment: c.end ? Alignment.centerRight : Alignment.centerLeft,
            child: i < cells.length ? cells[i] : const SizedBox.shrink()))
        else
          Expanded(flex: c.flex, child: Padding(
            padding: EdgeInsets.only(right: i == columns.length - 1 ? 0 : 14),
            child: Align(
              alignment: c.end ? Alignment.centerRight : Alignment.centerLeft,
              child: i < cells.length ? cells[i] : const SizedBox.shrink()))),
    ]),
  );

  @override
  Widget build(BuildContext context) => Theme(
    // Row buttons stay compact so a ledger line keeps its rhythm.
    data: Theme.of(context).copyWith(visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
    child: _table(),
  );

  Widget _table() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _cells([
        for (final c in columns) Text(trUpper(c.label), style: Ledger.caps),
      ], padding: const EdgeInsets.only(bottom: 8)),
      Container(height: 1, color: Ledger.ink),
      if (rows.isEmpty && empty != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 26),
          child: Text(empty!, textAlign: TextAlign.center,
            style: Ledger.small.copyWith(fontStyle: FontStyle.italic)),
        ),
      for (final r in rows) ...[
        _cells(r),
        const LedgerRule(color: Ledger.ruleSoft),
      ],
      if (total != null) ...[
        Container(height: 1, color: Ledger.ink),
        _cells(total!),
      ],
    ],
  );
}

/// Plain ledger cell text with the house figure style.
Text ledgerCell(String text, {bool strong = false, Color? color,
    bool figure = false, int maxLines = 2}) => Text(text,
  maxLines: maxLines, overflow: TextOverflow.ellipsis,
  style: figure
    ? Ledger.figure(14.5, color: color ?? Ledger.ink,
        weight: strong ? FontWeight.w700 : FontWeight.w600)
    : TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 14,
        color: color ?? Ledger.ink,
        fontWeight: strong ? FontWeight.w700 : FontWeight.w400));

/// Previous / label / next stepper in the house style (month, week, day).
class LedgerStepper extends StatelessWidget {
  const LedgerStepper({super.key, required this.label, required this.onPrev,
      required this.onNext, this.prevTip = 'Önceki', this.nextTip = 'Sonraki',
      this.onLabel, this.labelKey, this.size = 26});
  final String label;
  final VoidCallback onPrev, onNext;
  final VoidCallback? onLabel;
  final String prevTip, nextTip;
  final Key? labelKey;
  final double size;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, style: Ledger.title(size));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(tooltip: prevTip, onPressed: onPrev,
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.chevron_left, color: NohutBrand.green)),
      if (onLabel == null) KeyedSubtree(key: labelKey, child: text)
      else InkWell(key: labelKey, onTap: onLabel, child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4), child: text)),
      IconButton(tooltip: nextTip, onPressed: onNext,
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.chevron_right, color: NohutBrand.green)),
    ]);
  }
}

/// Five star icons (glyph-free, so they never render as boxes).
class LedgerStars extends StatelessWidget {
  const LedgerStars(this.score, {super.key, this.size = 15,
      this.color = NohutBrand.gold});
  final double? score;
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 1; i <= 5; i++)
        Icon(score == null ? Icons.star_border
            : score! >= i - 0.25 ? Icons.star
            : score! >= i - 0.75 ? Icons.star_half : Icons.star_border,
          size: size, color: score == null ? Ledger.rule : color),
    ],
  );
}
