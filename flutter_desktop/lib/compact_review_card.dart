import 'package:flutter/material.dart';
import 'brand.dart';
import 'ledger_ui.dart';

/// Compact, expandable card shared by Google and Trendyol feedback.
/// It explicitly distinguishes a star-only rating from a written comment.
class CompactReviewCard extends StatefulWidget {
  const CompactReviewCard({
    super.key,
    required this.platform,
    required this.score,
    required this.dateLabel,
    this.customerName,
    this.comment,
    this.orderNumber,
    this.orderCustomer,
    this.orderDate,
    this.deliveryDuration,
    this.products = const [],
    this.answerText,
    this.answerStatus,
    this.rejectedReason,
    this.awaitingVerification = false,
    this.onReply,
    this.replyBusy = false,
    this.replyLabel = 'Yanıtla',
    this.extraActions = const [],
    this.footnote,
    this.scores,
  });
  final String platform, dateLabel;
  final num? score;
  final String? customerName, comment, orderNumber, orderCustomer, orderDate;
  final String? deliveryDuration;
  final List<String> products;
  final String? answerText, answerStatus, rejectedReason;
  final bool awaitingVerification, replyBusy;
  final String replyLabel;
  final VoidCallback? onReply;
  /// Page-specific actions shown after Yanıtla / Detaylar (e.g. Okundu).
  final List<Widget> extraActions;
  final Widget? footnote;
  /// Teslimat · Paketleme · Lezzet of a Trendyol review.
  final Widget? scores;

  @override
  State<CompactReviewCard> createState() => _CompactReviewCardState();
}

class _CompactReviewCardState extends State<CompactReviewCard> {
  bool expanded = false;

  bool get hasComment => (widget.comment ?? '').trim().isNotEmpty;
  bool get hasAnswer => (widget.answerText ?? '').trim().isNotEmpty ||
      (widget.answerStatus ?? '').trim().isNotEmpty ||
      widget.awaitingVerification;
  bool get hasDetails =>
      (widget.orderNumber ?? '').isNotEmpty ||
      (widget.orderCustomer ?? '').isNotEmpty ||
      (widget.orderDate ?? '').isNotEmpty ||
      widget.products.isNotEmpty ||
      (widget.rejectedReason ?? '').isNotEmpty ||
      (widget.comment ?? '').length > 110 ||
      (widget.comment ?? '').contains('\n') ||
      (widget.answerText ?? '').length > 75;

  String get replyStatus {
    if (widget.awaitingVerification) return 'Platformda henüz doğrulanmadı';
    return switch ((widget.answerStatus ?? '').toUpperCase()) {
      'APPROVED' => 'Onaylandı',
      'REJECTED' => 'Reddedildi',
      'WAITING_FOR_APPROVE' => 'İnceleniyor',
      '' => 'Yanıt var',
      _ => widget.answerStatus!,
    };
  }

  Color get _scoreColor {
    final s = widget.score;
    if (s == null) return Ledger.muted;
    return s >= 4 ? Ledger.credit : s >= 3 ? Ledger.amber : Ledger.debit;
  }

  Color get _replyColor {
    if (widget.awaitingVerification) return Ledger.amber;
    return switch ((widget.answerStatus ?? '').toUpperCase()) {
      'REJECTED' => Ledger.debit,
      'APPROVED' => Ledger.credit,
      _ => Ledger.kicker,
    };
  }

  @override
  Widget build(BuildContext context) {
    final comment = widget.comment?.trim() ?? '';
    final reply = widget.answerText?.trim() ?? '';
    final compact = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 30)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4)),
      visualDensity: VisualDensity.compact,
    );
    // A feed entry, not a card: score column, text column, hairline below.
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: const BoxDecoration(border: Border(
        bottom: BorderSide(color: Ledger.ruleSoft))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 82,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.score == null ? '—'
                    : widget.score!.toStringAsFixed(1),
                  style: Ledger.figure(25, color: _scoreColor)),
                const SizedBox(height: 4),
                LedgerStars(widget.score?.toDouble(), size: 12),
              ],
            ),
          ),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(trUpper(widget.platform), style: Ledger.caps),
                  if ((widget.customerName ?? '').trim().isNotEmpty)
                    Text(widget.customerName!,
                      style: const TextStyle(fontFamily: NohutBrand.bodyFont,
                        fontWeight: FontWeight.w800, fontSize: 15.5,
                        color: NohutBrand.ink)),
                  Text(widget.dateLabel, style: Ledger.small),
                ],
              ),
              const SizedBox(height: 6),
              if (widget.scores != null) Padding(padding: const EdgeInsets.only(bottom: 7), child: widget.scores),
              if (widget.deliveryDuration != null) Padding(padding: const EdgeInsets.only(bottom: 7),
                child: Text(widget.deliveryDuration!, key: const ValueKey('review-delivery-duration'), style: Ledger.small)),
              if (hasComment)
                Text(comment,
                  maxLines: expanded ? null : 2,
                  overflow: expanded ? null : TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: NohutBrand.bodyFont,
                    color: NohutBrand.ink, height: 1.4, fontSize: 14.5))
              else
                Text('Yalnızca yıldız puanı · Yazılı yorum yok',
                  style: Ledger.small.copyWith(fontStyle: FontStyle.italic)),
              if (hasAnswer) ...[
                const SizedBox(height: 9),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 1, 0, 1),
                  decoration: BoxDecoration(border: Border(
                    left: BorderSide(color: _replyColor, width: 2))),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: reply.isEmpty
                          ? 'İşletme yanıtı · ' + replyStatus
                          : 'Yanıt · ' + replyStatus + ': ',
                        style: TextStyle(fontWeight: FontWeight.w700,
                          color: _replyColor)),
                      if (reply.isNotEmpty) TextSpan(text: reply),
                    ]),
                    maxLines: expanded ? null : 1,
                    overflow: expanded ? null : TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: NohutBrand.bodyFont,
                      fontSize: 12.5, color: NohutBrand.ink, height: 1.35),
                  ),
                ),
              ],
              if (expanded) ...[
                const SizedBox(height: 10),
                if ((widget.orderNumber ?? '').isNotEmpty)
                  _detail('Sipariş', '#' + widget.orderNumber!),
                if ((widget.orderDate ?? '').isNotEmpty)
                  _detail('Sipariş tarihi', widget.orderDate!),
                if ((widget.orderCustomer ?? '').isNotEmpty)
                  _detail('Sipariş müşterisi', widget.orderCustomer!),
                if (widget.products.isNotEmpty)
                  _detail('Ürünler', widget.products.join(', ')),
                if ((widget.rejectedReason ?? '').isNotEmpty)
                  _detail('Red nedeni', widget.rejectedReason!),
              ],
              if (hasDetails || widget.onReply != null ||
                  widget.extraActions.isNotEmpty) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 14,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.onReply != null)
                      TextButton.icon(
                        style: compact,
                        onPressed: widget.replyBusy ? null : widget.onReply,
                        icon: const Icon(Icons.reply_outlined, size: 16),
                        label: Text(widget.replyLabel),
                      ),
                    if (hasDetails)
                      TextButton.icon(
                        style: compact.copyWith(foregroundColor:
                          const WidgetStatePropertyAll(Ledger.muted)),
                        onPressed: () => setState(() => expanded = !expanded),
                        icon: Icon(expanded ? Icons.expand_less
                            : Icons.expand_more, size: 16),
                        label: Text(expanded ? 'Daha Az' : 'Detaylar'),
                      ),
                    ...widget.extraActions,
                  ],
                ),
              ],
              if (widget.footnote != null) ...[
                const SizedBox(height: 4),
                widget.footnote!,
              ],
            ],
          )),
        ],
      ),
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 130,
          child: Text(trUpper(label), style: Ledger.caps.copyWith(
            fontSize: 10.5, color: Ledger.muted))),
        Expanded(child: SelectableText(value,
          style: const TextStyle(fontFamily: NohutBrand.bodyFont,
            fontSize: 12.5, color: NohutBrand.ink))),
      ],
    ),
  );
}
