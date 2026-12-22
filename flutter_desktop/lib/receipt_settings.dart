/// Ayarlar › Yazıcı & Fiş (owner 2026-12-22): one printer, one test slip, the
/// paper rules and a live preview. The old second test and the status text
/// that repeated the printer name are gone.
library;

import 'package:flutter/material.dart';

import 'ledger_ui.dart';
import 'operations_ui.dart';
import 'pos_logic.dart';
import 'printer_management.dart';
import 'receipt_layout.dart';
import 'receipt_preview.dart';

/// Payment slips the POS sent but could not confirm.
List<Json> unclearPrintJobs(Json state) => [
  for (final j in asMaps(state['printJobs']))
    if (j['kind'] == 'paymentReceipt' && j['state'] == 'Kontrol gerekli') j,
];

class ReceiptSettings extends StatelessWidget {
  const ReceiptSettings({super.key, required this.state, required this.edit});
  final Json state;
  final EditState edit;

  void _set(void Function(Map cfg) change) => edit((s) =>
      change(s.putIfAbsent('settings', () => <String, dynamic>{}) as Map));

  Future<void> _retry(BuildContext context, Json j) async {
    if (!await confirmAction(context, 'Tekrar yazdır?',
        'Aynı çıktı iki kez basılabilir. Önce yazıcıyı kontrol edin.')) return;
    edit((s) {
      final job = (s['printJobs'] as List).cast<Map>()
          .firstWhere((x) => x['receiptRequestId'] == j['receiptRequestId']);
      if (job['state'] != 'Kontrol gerekli') throw const FormatException('Durum değişti');
      job['state'] = 'Bekliyor';
    });
  }

  Future<void> _partLength(BuildContext context, Map settings) async {
    final v = await askFields(context, 'Uzun fişi böl', [
      ('En fazla parça uzunluğu (mm)',
        '${settings['receiptMaxPartMm'] ?? ReceiptSplit.defaultMaxPartMm.round()}'),
    ], validate: (v) {
      final mm = double.tryParse(v.first.replaceAll(',', '.'));
      if (mm == null || !mm.isFinite || mm < ReceiptSplit.minMm || mm > ReceiptSplit.maxMm) {
        return 'Parça uzunluğu 80–1000 mm olmalı';
      }
      return null;
    });
    if (v != null) _set((cfg) => cfg['receiptMaxPartMm'] = double.parse(v.first.replaceAll(',', '.')));
  }

  Future<void> _topLead(BuildContext context, Map settings) async {
    final v = await askFields(context, 'Uzun fişte üst boşluk', [
      ('Logodan önceki boşluk (mm)',
        '${settings['receiptTopLeadMm'] ?? ReceiptSplit.defaultTopLeadMm.round()}'),
    ], validate: (v) {
      final mm = double.tryParse(v.first.replaceAll(',', '.'));
      if (mm == null || !mm.isFinite || mm < 0 || mm > ReceiptSplit.maxTopLeadMm) {
        return 'Üst boşluk 0–30 mm olmalı';
      }
      return null;
    });
    if (v != null) _set((cfg) => cfg['receiptTopLeadMm'] = double.parse(v.first.replaceAll(',', '.')));
  }

  Future<void> _reviewLink(BuildContext context, Map settings) async {
    final v = await askFields(context, 'Kodun bağlantısı', [
      ('Bağlantı (boş bırakırsanız Google Haritalar sayfanız)', '${settings['receiptReviewUrl'] ?? ''}'),
    ], validate: (v) => v.first.trim().isEmpty || isReviewLink(v.first.trim()) ? null : 'Bağlantı https:// ile başlamalı');
    if (v != null) _set((cfg) => cfg['receiptReviewUrl'] = v.first.trim());
  }

  Future<void> _dimensions(BuildContext context, Map settings) async {
    final v = await askFields(context, 'Kağıt ve Logo Ölçüleri', [
      ('Kağıt genişliği (mm)', '${settings['paperWidthMm'] ?? 57}'),
      ('Baskı genişliği (mm)', '${settings['printableWidthMm'] ?? 48}'),
      ('Üst / alt güvenli boşluk (mm)', '${settings['receiptMarginMm'] ?? 4}'),
      ('Yatay kaydırma (mm, + sağa)', '${settings['receiptOffsetMm'] ?? 0}'),
      ('Logo boyutu (mm)', '${settings['receiptLogoMm'] ?? 18}'),
      ('Sol / sağ boşluk (mm)', '${settings['receiptSidePaddingMm'] ?? 3}'),
    ],
    validate: (v) {
      final values = v
          .map((x) => double.tryParse(x.replaceAll(',', '.')))
          .toList();
      if (values.any((x) => x == null || !x.isFinite))
        return 'Sayısal ölçüler gerekli';
      final p = values.cast<double>();
      try {
        ReceiptDimensions({
          'paperWidthMm': p[0],
          'printableWidthMm': p[1],
          'receiptMarginMm': p[2],
          'receiptOffsetMm': p[3],
          'receiptLogoMm': p[4],
          'receiptSidePaddingMm': p[5],
        });
      } on FormatException catch (e) {
        return e.message;
      }
      if (settings['receiptTransport'] == 'escpos' &&
          p[3] != 0)
        return 'ESC/POS için yatay kaydırma 0 olmalı';

      if (p[0] < 40 ||
          p[0] > 80 ||
          p[1] < 30 ||
          p[1] > 48 ||
          p[1] > p[0] ||
          p[2] < 2 ||
          p[2] > 10 ||
          p[3].abs() > 10 ||
          p[4] < 10 ||
          p[4] > 25 ||
          p[5] < 0 ||
          p[5] > 8)
        return 'Ölçüler: kağıt 40–80, baskı 30–48, boşluk 2–10, kaydırma ±10, logo 10–25, sol/sağ 0–8 mm';
      return null;
    });
    if (v == null) return;
    _set((cfg) {
      for (final (i, key) in const ['paperWidthMm', 'printableWidthMm', 'receiptMarginMm',
          'receiptOffsetMm', 'receiptLogoMm', 'receiptSidePaddingMm'].indexed) {
        cfg[key] = double.parse(v[i].replaceAll(',', '.'));
      }
      cfg['receiptScale'] = 'actual';
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = state['settings'] as Map? ?? const {};
    final split = settings['receiptSplitLong'] != false;
    final escpos = settings['receiptTransport'] == 'escpos';
    String mm(String key, num fallback) {
      final v = settings[key] as num? ?? fallback;
      return v == v.roundToDouble() ? '${v.round()}' : '$v'.replaceAll('.', ',');
    }
    final unclear = unclearPrintJobs(state);
    final paper = LedgerSheet(child: Material(type: MaterialType.transparency, child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const LedgerHead(title: 'Kağıt ve düzen', size: 19),
        LedgerLine(label: 'Yazdırma yöntemi',
          note: escpos ? 'Sayfa uzunluğu sınırı yok. Yazıcı fiş modunda olmalı, etiket modunda değil.'
              : 'Fiş, resim olarak Windows sürücüsüne gider.',
          trailing: DropdownButton<String>(
            key: ValueKey('receipt-transport-${escpos ? 'escpos' : 'windows'}'),
            value: escpos ? 'escpos' : 'windows',
            underline: const SizedBox.shrink(),
            items: const [
              DropdownMenuItem(value: 'windows', child: Text('Windows · Fiş görseli')),
              DropdownMenuItem(value: 'escpos', child: Text('ESC/POS · Fiş modu')),
            ],
            onChanged: (v) {
              if (v != null) {
                _set((cfg) {
                  cfg['receiptTransport'] = v;
                  if (v == 'escpos') cfg['receiptOffsetMm'] = 0;
                });
              }
            })),
        LedgerLine(label: 'Ölçüler',
          note: 'Kağıt ${mm('paperWidthMm', 57)} mm · baskı ${mm('printableWidthMm', 48)} mm · '
              'logo ${mm('receiptLogoMm', 18)} mm · kenar ${mm('receiptSidePaddingMm', 3)} mm',
          trailing: TextButton(key: const ValueKey('receipt-dimensions'),
            onPressed: () => _dimensions(context, settings), child: const Text('Değiştir'))),
        LedgerLine(label: 'Uzun fişi böl', rule: split,
          note: split ? 'Uzun fiş arka arkaya parçalar halinde çıkar; satır kesilmez.'
              : 'Uzun fiş tek parça gider; yazıcı reddederse çıkmayabilir.',
          trailing: Switch.adaptive(key: const ValueKey('receipt-split-long'), value: split,
            onChanged: (v) => _set((cfg) => cfg['receiptSplitLong'] = v))),
        if (split) LedgerLine(label: 'Parça uzunluğu', rule: false, indent: 16,
          note: 'En fazla ${mm('receiptMaxPartMm', ReceiptSplit.defaultMaxPartMm)} mm',
          trailing: TextButton(key: const ValueKey('receipt-part-length'),
            onPressed: () => _partLength(context, settings), child: const Text('Değiştir'))),
        if (split && !escpos) LedgerLine(label: 'Uzun fişte üst boşluk', rule: false, indent: 16,
          note: '${mm('receiptTopLeadMm', ReceiptSplit.defaultTopLeadMm)} mm · Logo üstten kesilirse artırın, '
              'fazla boşluk çıkarsa azaltın.',
          trailing: TextButton(key: const ValueKey('receipt-top-lead'),
            onPressed: () => _topLead(context, settings), child: const Text('Değiştir'))),
        LedgerLine(label: 'Google yorum kodu', rule: false,
          note: settings['receiptReviewQr'] == false ? 'Kapalı. Fişin altında kod çıkmaz.'
              : 'Masa, Gel-Al ve online fişlerin altında çıkar. Müşteri okutunca Google’daki sayfanız açılır.',
          trailing: Switch.adaptive(key: const ValueKey('receipt-review-qr'), value: settings['receiptReviewQr'] != false,
            onChanged: (v) => _set((cfg) => cfg['receiptReviewQr'] = v))),
        if (settings['receiptReviewQr'] != false) LedgerLine(label: 'Kodun bağlantısı', rule: false, indent: 16,
          note: isReviewLink('${settings['receiptReviewUrl'] ?? ''}') ? '${settings['receiptReviewUrl']}' : 'Nohut Falafel · Google Haritalar',
          trailing: TextButton(key: const ValueKey('receipt-review-link'),
            onPressed: () => _reviewLink(context, settings), child: const Text('Değiştir'))),
      ])));
    final preview = LedgerSheet(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LedgerHead(title: 'Önizleme', size: 19, subtitle: 'Örnek hesap · ${mm('paperWidthMm', 57)} mm'),
      const SizedBox(height: 14),
      ReceiptPreview(
        settings: settings,
          order: {
            'id': 1,
            'dailyNumber': 1,
            'source': 'Masa',
            'table': 3,
            'createdAt': '2026-11-18T09:00:00Z',
            'batches': [
              {
                'id': 1,
                'lines': [
                  {'name': 'Falafel Dürüm', 'qty': 1, 'price': 140},
                  {'name': 'Ek Lavaş', 'qty': 1, 'price': 10},
                ],
              },
            ],
            'payments': [
              {'method': 'Nakit', 'amount': 150},
            ],
          },
      ),
    ]));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (unclear.isNotEmpty) ...[
        LedgerSheet(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LedgerHead(title: 'Çıkıp çıkmadığı belli olmayan fişler', size: 19, kicker: '${unclear.length} fiş'),
          for (final j in unclear)
            LedgerLine(label: 'Fiş çıktısını kontrol edin', note: '${j['error'] ?? ''}',
              trailing: TextButton(onPressed: () => _retry(context, j),
                child: const Text('Kontrol Ettim · Yeniden Dene'))),
        ])),
        const SizedBox(height: 14),
      ],
      PrinterManagementPanel(state: state, edit: edit),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, box) => box.maxWidth < 760
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [paper, const SizedBox(height: 14), preview])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: paper), const SizedBox(width: 16), SizedBox(width: 290, child: preview)])),
      const SizedBox(height: 14),
      const LedgerNote('Masa ve Gel-Al fişi siz isteyince basılır. Trendyol Go fişi, sipariş kabul edilince '
        'bir kez kendiliğinden basılır. Bu fişler mali fiş değildir.', title: 'Fiş ne zaman çıkar?'),
    ]);
  }
}
