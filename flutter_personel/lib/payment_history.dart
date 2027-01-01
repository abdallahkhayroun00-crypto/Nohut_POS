/// A read-only extract of recorded payroll payments, not a statutory bordro.
library;

import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as image;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'pos_api.dart' show Json, rows;

class PaymentHistory {
  PaymentHistory._(this.records);
  final List<Json> records;
  static bool _day(Object? v) {
    if (v is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) return false;
    final parsed = DateTime.tryParse(v);
    return parsed != null && parsed.toIso8601String().substring(0, 10) == v;
  }

  // Use only committed records. Pending mobile corrections must not disappear
  // from the extract or be represented as confirmed payments.
  factory PaymentHistory.fromMoney(Json data, {required bool team, required String employeeId,
      required String from, required String to, required String today}) {
    if (!_day(from) || !_day(to) || !_day(today) || from.compareTo(to) > 0 ||
        to.compareTo(today) > 0) {
      throw const FormatException('Geçmiş ve geçerli bir tarih aralığı seçin.');
    }
    if (DateTime.parse(today).difference(DateTime.parse(from)).inDays >= 120) {
      throw const FormatException('Ödeme geçmişi son 120 gün ile sınırlıdır.');
    }
    final key = team ? 'teamPayments' : 'payments';
    final pendingKey = team ? 'teamReceived' : 'received';
    if (data['status'] != 'ok' || data[key] is! List || data[pendingKey] is! List) {
      throw const FormatException('Ödeme kayıtları doğrulanamadı.');
    }
    bool mine(Json p) => !team || '${p['employeeId']}' == employeeId;
    if (rows(data[pendingKey]).any((p) => mine(p) &&
        const {'pending', 'processing', 'confirmed'}.contains(p['state']))) {
      throw const FormatException('POS kaydı bekleyen ödemeler var. Önce eşitleyin.');
    }
    final result = <Json>[], ids = <String>{};
    for (final p in rows(data[key]).where(mine)) {
      if (!_day(p['paidOn'])) throw const FormatException('Ödeme tarihi doğrulanamadı.');
      final day = p['paidOn'] as String;
      if (day.compareTo(from) < 0 || day.compareTo(to) > 0) continue;
      if (p['waiting'] == true || p['amountCents'] is! int ||
          !_day(p['weekStart']) || (p['id'] != null && !ids.add('${p['id']}')) ||
          !const {'Nakit', 'Havale/EFT', 'Karma'}.contains(p['method']) ||
          !const {'Ödeme', 'Avans'}.contains(p['kind'])) {
        throw const FormatException('Eksik veya yinelenen ödeme kaydı.');
      }
      result.add(Map<String, dynamic>.from(p));
    }
    result.sort((a, b) => '${a['paidOn']} ${a['id']}'.compareTo('${b['paidOn']} ${b['id']}'));
    return PaymentHistory._(result);
  }
  int get total => records.fold(0, (n, p) => n + (p['amountCents'] as int));
  Map<String, int> get months {
    final out = <String, int>{};
    for (final p in records) {
      final month = (p['paidOn'] as String).substring(0, 7);
      out[month] = (out[month] ?? 0) + (p['amountCents'] as int);
    }
    return out;
  }
}

String paymentTry(int cents) {
  final n = cents.abs();
  return '${cents < 0 ? '-' : ''}${n ~/ 100},${(n % 100).toString().padLeft(2, '0')} TL';
}

/// Branded payment history, not an employer-issued statutory payslip.
/// All amounts are taken from PaymentHistory; no calculated earnings or
/// inferred bank references. The signature area is always left blank.
Future<Uint8List> paymentHistoryPdf(PaymentHistory data, {required String employee,
    required String from, required String to, required String prepared,
    required String business, required String issuer, required String address,
    required String taxOffice, required String taxId, String employeeIdentity = '',
    bool centralHeader = false}) async {
  final base = pw.Font.ttf(await rootBundle.load('assets/Barlow-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/Barlow-Bold.ttf'));
  final logoBytes = await rootBundle.load('assets/nohut-logo.webp');
  final decoded = image.decodeImage(logoBytes.buffer.asUint8List(logoBytes.offsetInBytes, logoBytes.lengthInBytes));
  if (decoded == null) throw const FormatException('Logo yüklenemedi.');
  final logo = pw.MemoryImage(Uint8List.fromList(image.encodePng(decoded)));
  const title = 'Ödeme Geçmişi / Relevé des paiements';
  final doc = pw.Document(title: title, author: business);
  const green = PdfColor(18/255, 62/255, 48/255);
  const gold = PdfColor(165/255, 131/255, 54/255);
  const cream = PdfColor(246/255, 242/255, 231/255);
  const card = PdfColor(251/255, 249/255, 243/255);
  const muted = PdfColor(82/255, 100/255, 88/255);
  const ink = PdfColor(21/255, 44/255, 35/255);
  const rule = PdfColor(222/255, 223/255, 213/255);
  const white = PdfColors.white;
  pw.Widget text(String value, {double size = 11, bool strong = false,
    PdfColor color = ink, pw.TextAlign? align}) => pw.Text(value,
      style: pw.TextStyle(font: strong ? bold : base, fontSize: size, color: color), textAlign: align);
  pw.Widget gap(double height) => pw.SizedBox(height: height);
  pw.BoxDecoration frame(PdfColor color, {PdfColor? border}) => pw.BoxDecoration(
      color: color, borderRadius: const pw.BorderRadius.all(pw.Radius.circular(7)),
      border: border == null ? null : pw.Border.all(color: border, width: .6));
  pw.Widget field(String label, String value) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      text(label, size: 9, color: muted, strong: true),
      text(value.isEmpty ? '—' : value, size: 11.5, strong: true), gap(4),
    ]);
  pw.Widget details(String heading, List<pw.Widget> items) => pw.Container(
    padding: const pw.EdgeInsets.all(12), decoration: frame(card, border: rule),
    child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      text(heading, size: 11, strong: true, color: green),
      pw.Divider(color: rule, thickness: .6), ...items,
    ]));
  String date(String iso) => '${iso.substring(8,10)}.${iso.substring(5,7)}.${iso.substring(0,4)}';
  String method(Object? value) => switch (value) {
    'Havale/EFT' => 'Havale/EFT / Virement',
    'Nakit' => 'Nakit / Espèces',
    _ => 'Karma / Mixte',
  };
  String kind(Json p) => (p['amountCents'] as int) < 0
      ? 'Düzeltme / Correction'
      : p['kind'] == 'Avans' ? 'Avans / Avance' : 'Ücret / Salaire';
  pw.Widget masthead() => pw.Column(children: [
    pw.Container(height: 3, color: green),
    pw.Container(color: cream, padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: pw.Row(children: [
        pw.Image(logo, width: 64, height: 64, fit: pw.BoxFit.contain),
        pw.SizedBox(width: 12),
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          text(business, size: 12, color: green, strong: true),
          text('Ödeme Geçmişi', size: 25, strong: true, color: green),
          text('Relevé des paiements', size: 14, color: muted),
        ])),
      ])),
    pw.Container(height: 1, color: gold),
  ]);
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.all(32), maxPages: 30,
    theme: pw.ThemeData.withFont(base: base, bold: bold),
    footer: (ctx) => pw.Column(children: [
      pw.Divider(color: gold, thickness: .7),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        text('Ödeme kayıt özeti / Relevé des paiements enregistrés', size: 9, color: muted),
        text('${ctx.pageNumber} / ${ctx.pagesCount}', size: 9, color: muted),
      ]),
    ]),
    build: (_) => [
      masthead(), gap(12),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: details('İŞVEREN / EMPLOYEUR', [
          field('İşletme / Établissement', business),
          field('İşveren / Employeur', issuer),
          field('Adres / Adresse', address),
          field('Vergi dairesi / Bureau fiscal', taxOffice),
          field('Vergi no / Identifiant fiscal', taxId),
        ])),
        pw.SizedBox(width: 10),
        pw.Expanded(child: details('PERSONEL / SALARIÉ', [
          field('Ad Soyad / Nom et prénom', employee),
          if (employeeIdentity.isNotEmpty) field('TC/YKN (girilen / déclaré)', employeeIdentity),
          text(centralHeader
            ? 'İşveren bilgileri: merkezi kayıt / En-tête : données centralisées'
            : 'İşveren bilgileri: kullanıcı girişi / En-tête : saisi par l’utilisateur',
            size: 9, color: muted),
        ])),
      ]),
      gap(10),
      pw.Container(decoration: frame(green), padding: const pw.EdgeInsets.all(11),
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            text('ÖDEME DÖNEMİ / PÉRIODE', size: 9, color: white, strong: true),
            text('${date(from)} - ${date(to)}', size: 14, color: white, strong: true),
          ]),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            text('HAZIRLANDI / ÉTABLI LE', size: 9, color: white, strong: true),
            text(date(prepared), size: 14, color: white, strong: true),
          ]),
        ])),
      gap(12),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        text('Ödeme kayıtları / Paiements enregistrés', size: 14, strong: true, color: green),
        text('${data.records.length} kayıt / lignes', size: 9, color: muted),
      ]),
      gap(6),
      pw.TableHelper.fromTextArray(
        headers: ['Ödeme / Date', 'Hafta / Semaine', 'Tür / Type', 'Yöntem / Mode', 'Tutar / Montant'],
        data: [for (final p in data.records) [
          date(p['paidOn'] as String), date(p['weekStart'] as String), kind(p), method(p), paymentTry(p['amountCents'] as int),
        ]],
        headerStyle: pw.TextStyle(font: bold, color: white, fontSize: 9),
        headerDecoration: const pw.BoxDecoration(color: green),
        oddRowDecoration: const pw.BoxDecoration(color: cream),
        border: pw.TableBorder(horizontalInside: const pw.BorderSide(color: rule, width: .5)),
        cellAlignments: {4: pw.Alignment.centerRight},
        cellStyle: pw.TextStyle(font: base, color: ink, fontSize: 10),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      ),
      gap(10),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          text('Aylık toplamlar / Totaux mensuels', strong: true, color: green),
          for (final entry in data.months.entries) pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              text(entry.key, size: 10.5), text(paymentTry(entry.value), strong: true, size: 11),
            ])),
        ])),
        pw.SizedBox(width: 15),
        pw.Expanded(child: pw.Container(decoration: frame(cream, border: gold),
          padding: const pw.EdgeInsets.all(12),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            text('TOPLAM / TOTAL', size: 11, strong: true, color: green),
            pw.Align(alignment: pw.Alignment.centerRight, child: text(paymentTry(data.total), size: 20, strong: true, color: green)),
          ]))),
      ]),
      gap(14),
      pw.Container(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Divider(color: rule, thickness: .7),
        text('İşveren kaşe ve imzası', strong: true, color: green),
        text('Cachet et signature de l’employeur', size: 10, color: muted),
        gap(6),
        pw.Container(height: 48, decoration: frame(white, border: rule)),
      ])),
    ],
  ));
  return doc.save();
}
