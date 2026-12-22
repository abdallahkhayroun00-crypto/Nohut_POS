import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'notice.dart' show NoticeTone;

/// The shared page parts of the Windows POS. Owner 2026-12-22: every section
/// has the same look AND the same logic, so each page is built from these, in
/// this order: [NohutBar] (what am I looking at · actions, the main one last),
/// [NohutFigures] (the numbers), [LedgerTabs] (views), [NohutFilters]
/// (search and [NohutChip]s) and the content or one [NohutEmpty].

/// White card used by every part below.
BoxDecoration nohutCard({Color color = Colors.white, Color line = NohutBrand.line}) => BoxDecoration(
  color: color, borderRadius: BorderRadius.circular(NohutBrand.radius), border: Border.all(color: line));

/// First line of a page: [leading] (or kicker + title) on the left, buttons
/// on the right. Secondary buttons come first, the main button is the last.
class NohutBar extends StatelessWidget {
  const NohutBar({super.key, this.kicker, this.title, this.titleKey, this.subtitle, this.leading,
    this.actions = const [], this.primary});
  final String? kicker, title, subtitle;
  final Key? titleKey;
  final Widget? leading, primary;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final left = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (kicker != null) ...[
        Text(trUpper(kicker!), style: Ledger.caps, maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
      ],
      ?leading,
      if (title != null) Text(title!, key: titleKey, style: Ledger.title(26)),
      if (subtitle != null) ...[const SizedBox(height: 3), Text(subtitle!, style: Ledger.small)],
    ]);
    final buttons = [...actions, ?primary];
    if (buttons.isEmpty) return left;
    final right = Wrap(spacing: 10, runSpacing: 8, alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center, children: buttons);
    return LayoutBuilder(builder: (context, box) => box.maxWidth < 860
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          left, const SizedBox(height: 10), Align(alignment: Alignment.centerRight, child: right)])
      : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: left), const SizedBox(width: 16),
          // As wide as the buttons need, at most just over half the page.
          ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * .56), child: right)]));
  }
}

/// One number: icon, small-caps label, figure, one line of explanation.
class NohutFigure extends StatelessWidget {
  const NohutFigure({super.key, required this.icon, required this.label, required this.value,
    this.foot, this.footer, this.second, this.color, this.valueKey, this.onTap, this.alert = false});
  final IconData icon;
  final String label, value;
  final String? foot, second;
  final Widget? footer;
  /// Ink of the figure when it has a meaning (danger, success…).
  final Color? color;
  final Key? valueKey;
  final VoidCallback? onTap;
  /// Something waits for a decision: the card takes the colour's wash.
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? NohutBrand.ink, tone = color ?? NohutBrand.green;
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(children: [
        Container(width: 40, height: 40,
          decoration: BoxDecoration(color: tone.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(NohutBrand.controlRadius)),
          child: Icon(icon, size: 21, color: tone)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
          Text(trUpper(label), style: Ledger.caps.copyWith(letterSpacing: .8), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 3),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
            child: Text(value, key: valueKey, style: Ledger.figure(22, color: ink))),
          if (second != null) FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
            child: Text(second!, style: Ledger.figure(16, color: NohutBrand.green))),
          if (foot != null) ...[const SizedBox(height: 3),
            Tooltip(message: foot!, waitDuration: const Duration(milliseconds: 600),
              child: Text(foot!, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: Ledger.small.copyWith(fontSize: 12)))],
          if (footer != null) ...[const SizedBox(height: 5), footer!],
        ])),
        if (onTap != null) const Icon(Icons.chevron_right, size: 18, color: NohutBrand.faint),
      ]),
    );
    return Material(
      color: alert ? Color.alphaBlend(tone.withValues(alpha: .08), Colors.white) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NohutBrand.radius),
        side: BorderSide(color: alert ? tone.withValues(alpha: .5) : NohutBrand.line)),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? body : InkWell(onTap: onTap, child: body),
    );
  }
}

/// The row of numbers of a page: equal cards, balanced rows.
class NohutFigures extends StatelessWidget {
  const NohutFigures(this.children, {super.key, this.minWidth = 210});
  final List<Widget> children;
  final double minWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    if (children.isEmpty) return const SizedBox.shrink();
    const gap = 12.0;
    final n = children.length;
    final fit = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(1, n);
    final columns = (n / (n / fit).ceil()).ceil();
    return Column(children: [
      for (var i = 0; i < n; i += columns) ...[
        if (i > 0) const SizedBox(height: gap),
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var c = 0; c < columns; c++) ...[
            if (c > 0) const SizedBox(width: gap),
            Expanded(child: i + c < n ? children[i + c] : const SizedBox.shrink()),
          ],
        ])),
      ],
    ]);
  });
}

/// One filter. Selected is always the same green, in every section.
class NohutChip extends StatelessWidget {
  const NohutChip({super.key, required this.label, required this.selected, required this.onTap,
    this.icon, this.count, this.dot});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final String? count;
  /// Platform colour, only as a small dot.
  final Color? dot;

  @override
  Widget build(BuildContext context) => FilterChip(
    showCheckmark: false,
    visualDensity: VisualDensity.compact,
    avatar: icon != null ? Icon(icon, size: 16, color: selected ? Colors.white : NohutBrand.green)
      : dot != null ? Center(child: Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle,
          border: selected ? Border.all(color: Colors.white, width: 1.5) : null))) : null,
    label: Text(count == null ? label : '$label  $count'),
    selected: selected,
    onSelected: (_) => onTap(),
  );
}

/// The card with a page's search and filters, one row per question.
class NohutFilters extends StatelessWidget {
  const NohutFilters({super.key, required this.rows, this.footer});
  /// Caption (may be empty) and the chips / fields that answer it.
  final List<(String, List<Widget>)> rows;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    decoration: nohutCard(),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, (caption, children)) in rows.indexed) ...[
        if (i > 0) const SizedBox(height: 10),
        Row(children: [
          if (caption.isNotEmpty) SizedBox(width: 78, child: Text(trUpper(caption), style: Ledger.caps)),
          Expanded(child: Wrap(spacing: 8, runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center, children: children)),
        ]),
      ],
      if (footer != null) ...[const SizedBox(height: 10), footer!],
    ]),
  );
}

/// Nothing to show: what is missing, why, and the button that fixes it.
class NohutEmpty extends StatelessWidget {
  const NohutEmpty(this.title, {super.key, this.icon = Icons.inbox_outlined, this.text, this.action,
    this.card = true, this.compact = false});
  final String title;
  final String? text;
  final IconData icon;
  final Widget? action;
  /// Off when it already sits inside a card.
  final bool card, compact;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: EdgeInsets.symmetric(vertical: compact ? 16 : 32, horizontal: 20),
    decoration: card ? nohutCard() : null,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Container(width: compact ? 40 : 56, height: compact ? 40 : 56,
        decoration: const BoxDecoration(color: NohutBrand.fill, shape: BoxShape.circle),
        child: Icon(icon, size: compact ? 20 : 26, color: NohutBrand.green)),
      SizedBox(height: compact ? 8 : 12),
      Text(title, textAlign: TextAlign.center, style: compact
        ? Ledger.small.copyWith(fontSize: 13) : Ledger.title(18)),
      if (text != null) ...[const SizedBox(height: 4),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560),
          child: Text(text!, textAlign: TextAlign.center, style: Ledger.small))],
      if (action != null) ...[const SizedBox(height: 14), action!],
    ]),
  );
}

/// Title of one card or block inside a page: icon, serif title, explanation
/// and its buttons on the right.
class NohutCardHead extends StatelessWidget {
  const NohutCardHead(this.title, {super.key, this.icon, this.subtitle, this.action});
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(children: [
    if (icon != null) ...[
      Container(width: 36, height: 36,
        decoration: BoxDecoration(color: NohutBrand.green.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(NohutBrand.controlRadius)),
        child: Icon(icon, size: 19, color: NohutBrand.green)),
      const SizedBox(width: 12),
    ],
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Ledger.title(19)),
      if (subtitle != null) ...[const SizedBox(height: 2), Text(subtitle!, style: Ledger.small)],
    ])),
    if (action != null) ...[const SizedBox(width: 12), action!],
  ]);
}

/// One message inside a page: something is wrong, missing or just happened.
/// Same icons and colours as the pop-ups. (A quiet explanation is a
/// [LedgerNote].)
class NohutNote extends StatelessWidget {
  const NohutNote(this.text, {super.key, this.title, this.tone = NoticeTone.warning, this.textKey,
    this.actions = const [], this.onClose});
  final String text;
  final String? title;
  final NoticeTone tone;
  final Key? textKey;
  final List<Widget> actions;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final body = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(tone.icon, size: 20, color: tone.ink),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (title != null) ...[
          Text(title!, style: Ledger.title(17).copyWith(color: tone.ink)), const SizedBox(height: 2)],
        Text(text, key: textKey, style: Ledger.small.copyWith(fontSize: 13, color: NohutBrand.ink)),
      ])),
    ]);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
      decoration: nohutCard(color: tone.wash, line: tone.ink.withValues(alpha: .3)),
      child: Row(children: [
        Expanded(child: body),
        for (final a in actions) ...[const SizedBox(width: 8), a],
        if (onClose != null) IconButton(visualDensity: VisualDensity.compact, tooltip: 'Kapat',
          onPressed: onClose, icon: const Icon(Icons.close, size: 18)),
      ]),
    );
  }
}
