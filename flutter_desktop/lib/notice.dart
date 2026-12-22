/// One look for everything the POS asks, answers or warns about (owner
/// 2026-12-22): the same icon tile, kicker and colours in the approval
/// pop-ups, the result messages and the warnings, with every detail as its
/// own row.
library;

import 'package:flutter/material.dart';

import 'brand.dart';

enum NoticeTone {
  /// Asks for a decision.
  ask('ONAY', Icons.help_outline, NohutBrand.green, NohutBrand.successSoft),
  success('TAMAM', Icons.check_circle_outline, NohutBrand.success, NohutBrand.successSoft),
  info('BİLGİ', Icons.info_outline, NohutBrand.info, NohutBrand.infoSoft),
  warning('DİKKAT', Icons.warning_amber_rounded, NohutBrand.warning, NohutBrand.warningSoft),
  danger('OLMADI', Icons.error_outline, NohutBrand.danger, NohutBrand.dangerSoft);

  const NoticeTone(this.kicker, this.icon, this.ink, this.wash);
  final String kicker;
  final IconData icon;
  final Color ink, wash;
}

class NoticeIcon extends StatelessWidget {
  const NoticeIcon({super.key, required this.icon, required this.ink, required this.wash, this.size = 28});
  NoticeIcon.tone(NoticeTone tone, {super.key, IconData? icon, this.size = 28})
      : icon = icon ?? tone.icon, ink = tone.ink, wash = tone.wash;
  final IconData icon;
  final Color ink, wash;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(size * .43),
    decoration: BoxDecoration(color: wash, borderRadius: BorderRadius.circular(NohutBrand.radius)),
    child: Icon(icon, color: ink, size: size),
  );
}

/// The head of a pop-up: icon tile, small kicker, Bree title.
class NoticeTitle extends StatelessWidget {
  const NoticeTitle(this.title, {super.key, this.tone = NoticeTone.ask, this.kicker, this.icon});
  final String title;
  final NoticeTone tone;
  final String? kicker;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Row(children: [
    NoticeIcon.tone(tone, icon: icon),
    const SizedBox(width: 14),
    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(kicker ?? tone.kicker, style: TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 12,
        letterSpacing: 1.2, fontWeight: FontWeight.w800, color: tone.ink)),
      Text(title, style: const TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 22,
        height: 1.2, color: NohutBrand.green)),
    ])),
  ]);
}

/// Splits "Tutar: 270,00 ₺" into a label and a value; null for a sentence.
(String, String)? noticeFact(String line) {
  final m = RegExp(r'^([^:.!?\n]{2,24}): (.+)$').firstMatch(line.trim());
  return m == null ? null : (m[1]!, m[2]!);
}

/// Details, one row each: "Etiket: değer" lines as a small table, product
/// lines in their own boxes, sentences as plain text.
class NoticeDetails extends StatelessWidget {
  const NoticeDetails(this.text, {super.key, this.items = const []});
  final String text;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    final lines = [for (final l in text.split('\n')) if (l.trim().isNotEmpty) l.trim()];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      for (final line in lines)
        if (noticeFact(line) case (final label, final value))
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: NohutBrand.lineSoft))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 120, child: Text(label, style: const TextStyle(color: NohutBrand.muted, fontSize: 13.5))),
              Expanded(child: Text(value, textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: NohutBrand.ink))),
            ]))
        else
          Padding(padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(line, style: const TextStyle(fontSize: 14, height: 1.4, color: NohutBrand.ink))),
      if (items.isNotEmpty) const SizedBox(height: 8),
      for (final item in items) NoticeItem(item),
    ]);
  }
}

class NoticeItem extends StatelessWidget {
  const NoticeItem(this.text, {super.key, this.trailing});
  final String text;
  final String? trailing;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 6),
    padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
    decoration: BoxDecoration(color: NohutBrand.cream, borderRadius: BorderRadius.circular(NohutBrand.controlRadius)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Text(text, style: const TextStyle(fontSize: 14.5))),
      if (trailing != null) Padding(padding: const EdgeInsets.only(left: 12),
        child: Text(trailing!, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700))),
    ]),
  );
}

ButtonStyle get dangerButton => FilledButton.styleFrom(
  backgroundColor: NohutBrand.danger, foregroundColor: Colors.white);

/// Asks before something happens. True only on the confirm button.
Future<bool> askNotice(BuildContext context, String title, String detail, {
  String confirm = 'Onayla', String cancel = 'Vazgeç', NoticeTone tone = NoticeTone.ask,
  String? kicker, IconData? icon, List<String> items = const [], Key? confirmKey,
}) async => await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
  title: NoticeTitle(title, tone: tone, icon: icon,
    kicker: kicker ?? (tone == NoticeTone.danger ? 'DİKKAT · GERİ ALINAMAZ' : null)),
  content: SizedBox(width: 440, child: SingleChildScrollView(child: NoticeDetails(detail, items: items))),
  actions: [
    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(cancel)),
    FilledButton(key: confirmKey, style: tone == NoticeTone.danger ? dangerButton : null,
      onPressed: () => Navigator.pop(ctx, true), child: Text(confirm)),
  ],
)) ?? false;

/// A result or a warning at the bottom of the screen. Errors stay longer and
/// always have a close button.
SnackBar noticeBar(String text, {NoticeTone? tone, String? title, List<String> details = const []}) =>
  _noticeBar(text, tone ?? noticeToneOf(text), title, details);

/// Messages come from many places as plain text: what did not work must never
/// look like a success.
NoticeTone noticeToneOf(String text) => RegExp(
  r'(lamadı|lemedi|namadı|nemedi|yamadı|yemedi|lamaz|lemez|nemez|namaz|bulunmuyor|başarısız|geçersiz|çakış|belirsiz|gerekli|olmalı|bulunamadı|seçin\b|girin\.|değişti\. |Exception|[Hh]ata\b|^Önce |\byok\.)')
  .hasMatch(text) ? NoticeTone.danger : NoticeTone.success;

SnackBar _noticeBar(String text, NoticeTone tone, String? title, List<String> details) {
  final stay = tone == NoticeTone.danger || tone == NoticeTone.warning;
  return SnackBar(
    behavior: SnackBarBehavior.floating,
    backgroundColor: NohutBrand.card,
    elevation: 8,
    padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
    duration: Duration(seconds: stay ? 9 : details.isEmpty ? 4 : 6),
    showCloseIcon: true,
    closeIconColor: NohutBrand.muted,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NohutBrand.radius),
      side: BorderSide(color: tone.ink, width: 1.4)),
    content: Row(children: [
      NoticeIcon.tone(tone, size: 22),
      const SizedBox(width: 12),
      Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title ?? tone.kicker, style: TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 11.5,
          letterSpacing: 1.1, fontWeight: FontWeight.w800, color: tone.ink)),
        Text(text, maxLines: 5, overflow: TextOverflow.ellipsis, style: const TextStyle(
          fontFamily: NohutBrand.bodyFont, fontSize: 15, fontWeight: FontWeight.w600, color: NohutBrand.ink)),
        for (final d in details.take(6))
          Text(d, style: const TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 13, color: NohutBrand.muted)),
      ])),
    ]),
  );
}

void showNotice(BuildContext context, String text, {NoticeTone? tone, String? title,
    List<String> details = const []}) =>
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(noticeBar(text, tone: tone, title: title, details: details));
