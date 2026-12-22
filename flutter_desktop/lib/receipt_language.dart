/// The guest's slip in Turkish, English or Arabic (owner 2026-12-22). The
/// slip itself is written once, in Turkish; only the printed picture changes.
/// Kitchen slips and everything that is saved stay Turkish.
library;

import 'package:flutter/material.dart';

import 'ledger_ui.dart';
import 'nohut_ui.dart' show NohutChip;
import 'pos_logic.dart' show Json, asMaps;

enum ReceiptLanguage {
  tr('Türkçe'), en('English'), ar('العربية');
  const ReceiptLanguage(this.label);
  final String label;
  static ReceiptLanguage of(Object? name) => values.where((l) => l.name == name).firstOrNull ?? tr;
}

const _mark = '\u2060dil:';

/// Product names of the QR menu that have a translation.
Map<String, String> receiptNames(Json state, ReceiptLanguage language) {
  final out = <String, String>{};
  if (language == ReceiptLanguage.tr) return out;
  for (final p in asMaps(state['localMenu'])) {
    for (final key in const ['names', 'displayName']) {
      final names = p[key];
      final to = names is Map ? '${names[language.name] ?? ''}'.trim() : '';
      if (to.isEmpty) continue;
      out['${p['name']}'.trim()] = to;
      final tr = '${(names as Map)['tr'] ?? ''}'.trim();
      if (tr.isNotEmpty) out[tr] = to;
    }
  }
  return out..remove('');
}

/// [text] marked for the renderer, with the product names already changed.
String receiptInLanguage(String text, ReceiptLanguage language, Json state) {
  if (language == ReceiptLanguage.tr) return text;
  final names = receiptNames(state, language);
  String line(String raw) {
    final item = RegExp(r'^(\d+(?:,\d+)? × )(.*?)( · -?[\d.,]+ ₺)?$').firstMatch(raw);
    if (item != null && names[item[2]] != null) return '${item[1]}${names[item[2]]}${item[3] ?? ''}';
    final part = RegExp(r'^(  › )(.*?)( · .*)?$').firstMatch(raw);
    if (part != null && names[part[2]] != null) return '${part[1]}${names[part[2]]}${part[3] ?? ''}';
    return raw;
  }
  return '$_mark${language.name}\n${text.split('\n').map(line).join('\n')}';
}

(ReceiptLanguage, String) readReceiptLanguage(String text) {
  if (!text.startsWith(_mark)) return (ReceiptLanguage.tr, text);
  final end = text.indexOf('\n');
  return (ReceiptLanguage.of(text.substring(_mark.length, end)), text.substring(end + 1));
}

const _words = <(String, String, String)>[
  ('TOPLU HESAP ÖZETİ', 'COMBINED BILL', 'الحساب المجمّع'),
  ('HESAP ÖZETİ', 'BILL', 'الحساب'),
  ('SİPARİŞ FİŞİ', 'ORDER', 'الطلب'),
  ('MALİ FİŞ DEĞİLDİR', 'NOT A TAX RECEIPT', 'ليست فاتورة ضريبية'),
  ('Afiyet olsun!', 'Enjoy your meal!', 'بالهناء والشفاء!'),
  ('ÖDENDİ', 'PAID', 'مدفوع'),
  ('EK SİPARİŞ', 'ADDED ORDER', 'طلب إضافي'),
  ('Ara toplam', 'Subtotal', 'المجموع قبل الخصم'),
  ('TOPLAM', 'TOTAL', 'المجموع'),
  ('Ödenen', 'Paid', 'المدفوع'),
  ('Sipariş kalanı', 'Left for this order', 'باقي هذا الطلب'),
  ('Kalan', 'Left to pay', 'الباقي'),
  ('İndirim', 'Discount', 'خصم'),
  ('Alınan', 'Received', 'المستلم'),
  ('Para üstü', 'Change', 'الباقي لكم'),
  ('Nakit', 'Cash', 'نقداً'),
  ('Kart', 'Card', 'بطاقة'),
  ('Müşteri:', 'Guest:', 'الزبون:'),
  ('ödenmemiş sipariş', 'unpaid orders', 'طلبات غير مدفوعة'),
  ('Açık Hesap', 'Open account', 'حساب مفتوح'),
  ('Paket Servis', 'Delivery', 'توصيل'),
  ('Telefon', 'Phone', 'هاتف'),
  ('Gel-Al', 'Takeaway', 'سفري'),
  ('Masa', 'Table', 'طاولة'),
  ('Sipariş', 'Order', 'الطلب'),
  ('Saat', 'Time', 'الساعة'),
  ('Çıkar:', 'Without:', 'بدون:'),
  ('Ekstra:', 'Extra:', 'إضافة:'),
  ('Yarım porsiyon', 'Half portion', 'نصف حصة'),
  ('Çok acılı', 'Extra hot', 'حار جداً'),
  ('Az acılı', 'Mild', 'حار قليلاً'),
  ('Acısız', 'Not spicy', 'بدون حار'),
  ('Göbek marul', 'Lettuce', 'خس'),
  ('Tarator sos', 'Tarator sauce', 'صلصة طرطور'),
  ('Tahinli sos', 'Tahini sauce', 'صلصة طحينة'),
  ('Domates', 'Tomato', 'طماطم'),
  ('Salatalık', 'Cucumber', 'خيار'),
  ('Turşu', 'Pickles', 'مخلل'),
  ('Nane', 'Mint', 'نعناع'),
  ('Not:', 'Note:', 'ملاحظة:'),
  ('NOT:', 'NOTE:', 'ملاحظة:'),
  ('Bizi Google’da değerlendirin', 'Rate us on Google', 'قيّمونا على جوجل'),
  ('Kamerayla okutun, bir dakika sürer', 'Scan with your camera, it takes a minute', 'صوّروا الرمز بالكاميرا، دقيقة واحدة'),
];

/// Whole words only, so a guest's name or a note is never cut into.
String receiptWord(String text, ReceiptLanguage language) {
  if (language == ReceiptLanguage.tr) return text;
  var out = text;
  for (final (tr, en, ar) in _words) {
    if (!out.contains(tr)) continue;
    out = out.replaceAll(RegExp('(?<![A-Za-zÇĞİÖŞÜçğıöşü])${RegExp.escape(tr)}(?![A-Za-zÇĞİÖŞÜçğıöşü])'),
      language == ReceiptLanguage.en ? en : ar);
  }
  return out;
}

/// Three buttons above a slip's preview.
class ReceiptLanguagePick extends StatelessWidget {
  const ReceiptLanguagePick({super.key, required this.value, required this.onChanged});
  final ReceiptLanguage value;
  final ValueChanged<ReceiptLanguage> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
    const Text('FİŞ DİLİ', style: Ledger.caps),
    for (final l in ReceiptLanguage.values)
      NohutChip(key: ValueKey('receipt-language-${l.name}'), label: l.label, selected: l == value, onTap: () => onChanged(l)),
  ]);
}
