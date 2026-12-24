import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'notice.dart';
import 'order_reporting.dart';
import 'pos_logic.dart';
import 'trendyol_admin.dart' show tgoContestReasons;
import 'trendyol_go_readonly.dart';
import 'trendyol_go_ui.dart' show openExternalPage;
import 'trendyol_returns.dart';

const _panel = 'https://partner.tgoyemek.com/';

(Color, Color) _tone(String state) => switch (state) {
  'waiting' => (NohutBrand.danger, NohutBrand.dangerSoft),
  'review' => (NohutBrand.info, NohutBrand.infoSoft),
  'accepted' || 'partly' => (NohutBrand.warning, NohutBrand.warningSoft),
  'rejected' => (NohutBrand.success, NohutBrand.successSoft),
  _ => (NohutBrand.muted, NohutBrand.fill),
};

/// The requests of [returns] as cards, two beside each other when they fit.
class TgoReturnCards extends StatelessWidget {
  const TgoReturnCards({super.key, required this.returns, required this.state, required this.now,
    required this.integration, this.onOpenOrder});
  final List<Json> returns;
  final Json state;
  final DateTime now;
  final TrendyolGoReadonly integration;
  final ValueChanged<Json>? onOpenOrder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final width = box.maxWidth < 900 || returns.length < 2 ? box.maxWidth : (box.maxWidth - 12) / 2;
    return Wrap(spacing: 12, runSpacing: 12, children: [
      for (final r in returns) SizedBox(width: width, child: TgoReturnCard(
        key: ValueKey('return-${r['id']}'), row: r, order: tgoReturnOrder(state, r), now: now,
        canWrite: integration.canWrite && !integration.writing, onOpenOrder: onOpenOrder,
        onAnswer: (ids, reason, note) => integration.answerReturn(r, ids, contestReason: reason, note: note))),
    ]);
  });
}

class TgoReturnCard extends StatelessWidget {
  const TgoReturnCard({super.key, required this.row, required this.order, required this.now,
    required this.onAnswer, this.canWrite = false, this.onOpenOrder});
  final Json row;
  final Json? order;
  final DateTime now;
  final bool canWrite;
  final Future<bool> Function(List<String> itemIds, int? contestReason, String note) onAnswer;
  final ValueChanged<Json>? onOpenOrder;

  Future<void> _send(BuildContext context, {required bool accept}) async {
    final choice = await showDialog<_Answer>(context: context,
      builder: (_) => _AnswerDialog(row: row, order: order, accept: accept));
    if (choice == null || !context.mounted) return;
    try {
      final done = await onAnswer(choice.ids, choice.reason, choice.note);
      if (!context.mounted) return;
      showNotice(context, done
        ? accept ? 'İade onaylandı ve satıştan düşüldü.' : 'Sorun Trendyol\'a bildirildi, inceleme başladı.'
        : 'Cevap gönderildi ama yeni durum henüz görünmüyor. Tekrar göndermeden önce Trendyol panelini kontrol edin.');
    } catch (e) {
      if (context.mounted) {
        showNotice(context, e is FormatException ? e.message
          : 'Trendyol\'dan cevap alınamadı. Tekrar göndermeden önce paneli kontrol edin.', tone: NoticeTone.danger);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = tgoReturnState(row), waiting = state == 'waiting';
    final (ink, wash) = _tone(state);
    final deadline = tgoReturnDeadline(row), images = tgoReturnImages(row);
    final reason = tgoReturnReason(row), note = tgoReturnNote(row), outcome = tgoReturnOutcome(row);
    final refund = tgoReturnRefundCents(row);
    Widget info(String label, String value) => Padding(padding: const EdgeInsets.only(top: 5), child: Row(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 118, child: Text(label, style: const TextStyle(color: NohutBrand.muted, fontSize: 13))),
        Expanded(child: Text(value, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
      ]));
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: nohutCard(line: waiting ? NohutBrand.danger : NohutBrand.line),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.assignment_return_outlined, size: 22, color: ink),
          const SizedBox(width: 9),
          Expanded(child: Text('Sipariş #${row['orderNumber']}', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: Ledger.title(18))),
          const SizedBox(width: 8),
          Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: wash, borderRadius: BorderRadius.circular(14)),
            child: Text(tgoReturnLabel(state), style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 12.5))),
        ]),
        if (waiting && deadline != null) ...[
          const SizedBox(height: 10),
          Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: NohutBrand.dangerSoft, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              const Icon(Icons.timer_outlined, size: 18, color: NohutBrand.danger),
              const SizedBox(width: 8),
              Expanded(child: Text('${tgoReturnTimeLeft(row, now)} · son cevap ${receiptStamp(deadline.toIso8601String())}',
                style: const TextStyle(color: NohutBrand.danger, fontWeight: FontWeight.w800))),
              const Tooltip(message: 'İade saatinden 24 saat sonrası. Kesin süre Trendyol panelinde yazar.',
                child: Icon(Icons.info_outline, size: 17, color: NohutBrand.danger)),
            ])),
        ],
        const SizedBox(height: 10),
        for (final l in tgoReturnLines(row, order)) Padding(padding: const EdgeInsets.only(bottom: 3),
          child: Text(l, style: const TextStyle(fontWeight: FontWeight.w700, color: NohutBrand.ink))),
        if (reason.isNotEmpty) info('Neden', reason),
        if (note.isNotEmpty) info('Müşteri notu', note),
        info('İade saati', receiptStamp(row['createdAt'])),
        if (row['refundType'] == 'PRODUCT_RESEND') info('Tür', 'Para değil, ürün yeniden gönderilecek'),
        if (outcome.isNotEmpty) info('Sonuç', outcome),
        const Divider(height: 20),
        Row(children: [
          Expanded(child: Text(order?['totalCents'] is int
            ? 'Sipariş ${formatTry(order!['totalCents'] as int)}' : 'Sipariş bu bilgisayarda yok',
            style: const TextStyle(color: NohutBrand.muted))),
          Text(refund > 0 ? 'Satıştan düşen ${formatTry(refund)}' : 'İade ${formatTry(row['totalCents'] as int? ?? 0)}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (waiting) FilledButton.icon(key: ValueKey('return-accept-${row['id']}'),
            onPressed: canWrite ? () => _send(context, accept: true) : null,
            icon: const Icon(Icons.check, size: 18), label: const Text('İadeyi Onayla')),
          if (waiting) OutlinedButton.icon(key: ValueKey('return-contest-${row['id']}'),
            onPressed: canWrite ? () => _send(context, accept: false) : null,
            icon: const Icon(Icons.report_problem_outlined, size: 18), label: const Text('Sorun Bildir')),
          for (final (i, u) in images.indexed) OutlinedButton.icon(onPressed: () => openExternalPage(context, u),
            icon: const Icon(Icons.photo_outlined, size: 18), label: Text(images.length == 1 ? 'Fotoğraf' : 'Fotoğraf ${i + 1}')),
          if (order != null && onOpenOrder != null) TextButton.icon(onPressed: () => onOpenOrder!(order!),
            icon: const Icon(Icons.receipt_long_outlined, size: 18), label: const Text('Siparişi Gör')),
          TextButton.icon(onPressed: () => openExternalPage(context, _panel),
            icon: const Icon(Icons.open_in_new, size: 18), label: const Text('Trendyol Paneli')),
        ]),
      ]),
    );
  }
}

class _Answer {
  const _Answer(this.ids, this.reason, this.note);
  final List<String> ids;
  final int? reason;
  final String note;
}

/// The last step before a real answer goes to Trendyol: which products, how
/// much, and for "Sorun Bildir" why.
class _AnswerDialog extends StatefulWidget {
  const _AnswerDialog({required this.row, required this.order, required this.accept});
  final Json row;
  final Json? order;
  final bool accept;

  @override
  State<_AnswerDialog> createState() => _AnswerDialogState();
}

class _AnswerDialogState extends State<_AnswerDialog> {
  late final items = [for (final i in asMaps(widget.row['items'])) if (i['status'] == 'WaitingInAction') i];
  late final chosen = {for (final i in items) '${i['id']}'};
  int? reason;
  String note = '';

  int get sum => items.where((i) => chosen.contains('${i['id']}')).fold(0, (n, i) => n + (i['priceCents'] as int? ?? 0));

  @override
  Widget build(BuildContext context) {
    final accept = widget.accept, ready = chosen.isNotEmpty && (accept || reason != null && note.trim().isNotEmpty);
    return AlertDialog(
      title: NoticeTitle(accept ? 'İadeyi Onayla' : 'Sorun Bildir', tone: accept ? NoticeTone.danger : NoticeTone.warning,
        kicker: 'SİPARİŞ #${widget.row['orderNumber']}'),
      content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(accept ? 'Hangi ürünlerin parası geri verilsin?' : 'Hangi ürünler için sorun bildiriyorsunuz?'),
          for (final i in items) CheckboxListTile(
            key: ValueKey('return-item-${i['id']}'), contentPadding: EdgeInsets.zero, dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: chosen.contains('${i['id']}'),
            onChanged: (v) => setState(() => v == true ? chosen.add('${i['id']}') : chosen.remove('${i['id']}')),
            title: Text(tgoReturnLines({'items': [i]}, widget.order).first, style: const TextStyle(fontWeight: FontWeight.w700))),
          if (!accept) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(key: const ValueKey('return-reason'), isExpanded: true, initialValue: reason,
              decoration: const InputDecoration(labelText: 'Neden'),
              items: [for (final e in tgoContestReasons.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() => reason = v)),
            const SizedBox(height: 10),
            TextField(key: const ValueKey('return-note'), maxLines: 3, maxLength: 500,
              decoration: const InputDecoration(labelText: 'Açıklama'), onChanged: (v) => setState(() => note = v)),
          ],
          const SizedBox(height: 10),
          Text('Toplam ${formatTry(sum)}', textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          const SizedBox(height: 8),
          Text(accept ? 'Cevap hemen Trendyol\'a gider. Bu tutar müşteriye iade edilir ve geri alınamaz.'
            : 'Cevap hemen Trendyol\'a gider. Kararı Trendyol verir.',
            style: const TextStyle(color: NohutBrand.muted, fontSize: 13)),
        ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('return-send'), style: accept ? dangerButton : null,
          onPressed: ready ? () => Navigator.pop(context, _Answer(chosen.toList(), accept ? null : reason, note)) : null,
          child: Text(accept ? '${formatTry(sum)} İade Et' : 'Trendyol\'a Bildir')),
      ],
    );
  }
}

/// One line on Genel Bakış and above the orders while a request waits.
class TgoReturnAlert extends StatelessWidget {
  const TgoReturnAlert({super.key, required this.state, required this.now, required this.onOpen});
  final Json state;
  final DateTime now;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final rows = waitingTgoReturns(state);
    if (rows.isEmpty) return const SizedBox.shrink();
    final total = rows.fold<int>(0, (n, r) => n + (r['totalCents'] as int? ?? 0));
    return Padding(padding: const EdgeInsets.only(bottom: 12), child: NohutNote(
      [if (rows.length == 1) 'Sipariş #${rows.first['orderNumber']}', formatTry(total), tgoReturnTimeLeft(rows.first, now)].join(' · '),
      title: rows.length == 1 ? 'Trendyol Go iade talebi cevap bekliyor' : '${rows.length} Trendyol Go iade talebi cevap bekliyor',
      tone: NoticeTone.danger,
      actions: [FilledButton(key: const ValueKey('return-alert-open'), onPressed: onOpen, child: const Text('İadeyi Aç'))]));
  }
}
