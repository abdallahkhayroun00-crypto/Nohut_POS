import 'package:flutter/material.dart';

import 'notice.dart';
import 'pos_logic.dart';
import 'receipt_language.dart';
import 'receipt_preview.dart';

/// Shows a guest's slip before it is printed and asks for its language.
/// Returns the text to print, or null.
Future<String?> askSlip(BuildContext context, {required String title, required String note, required String text,
    required Json state, String confirm = 'Yazdır', Key? confirmKey}) {
  final settings = state['settings'] as Map?;
  final ready = '${settings?['printerName'] ?? ''}'.trim().isNotEmpty;
  var language = ReceiptLanguage.tr;
  return showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
    final slip = receiptInLanguage(text, language, state);
    return AlertDialog(
      title: NoticeTitle(title, icon: Icons.receipt_long_outlined, kicker: 'FİŞ'),
      content: SizedBox(width: 360, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(note),
          const SizedBox(height: 12),
          ReceiptLanguagePick(value: language, onChanged: (v) => set(() => language = v)),
          const SizedBox(height: 12),
          ReceiptPreview(text: slip, settings: settings),
        ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
        FilledButton.icon(key: confirmKey, onPressed: ready ? () => Navigator.pop(ctx, slip) : null,
          icon: const Icon(Icons.print_outlined, size: 18), label: Text(ready ? confirm : 'Yazıcı seçilmedi')),
      ]);
  }));
}

/// After a payment: print or not, and in which language.
Future<ReceiptLanguage?> askPaymentSlip(BuildContext context) {
  var language = ReceiptLanguage.tr;
  return showDialog<ReceiptLanguage>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
    title: const NoticeTitle('Fiş yazdırılsın mı?', icon: Icons.receipt_long_outlined),
    content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Bu ödeme için hesap özeti yazdırabilirsiniz. Mali fiş ödeme cihazından alınır.'),
      const SizedBox(height: 14),
      ReceiptLanguagePick(value: language, onChanged: (v) => set(() => language = v)),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
      FilledButton(onPressed: () => Navigator.pop(ctx, language), child: const Text('Evet · Yazdır')),
    ])));
}
