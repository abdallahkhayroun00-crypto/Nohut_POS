/// A read-only extract of recorded payroll payments, not a statutory bordro.
library;

import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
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

Future<Uint8List> paymentHistoryPdf(PaymentHistory data, {required String employee,
    required String from, required String to, required String prepared,
    required String business, required String issuer, required String address,
    required String taxOffice, required String taxId, String employeeIdentity = ''}) async {
  final base = pw.Font.ttf(await rootBundle.load('assets/Barlow-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/Barlow-Bold.ttf'));
  final doc = pw.Document(title: 'Ödeme Geçmişi / Relevé des paiements', author: 'Nohut Falafel');
  const ink = PdfColor(0.07, 0.23, 0.18);
  final note = 'POS kayıt özeti; resmi ücret bordrosu, banka dekontu veya çalışma izni değildir. '
      'Kayıt kapsamı POS ve eşitleme durumuna bağlıdır. Kayıt kimliği sağlanmayan satırlar sunulduğu gibi listelenir. Banka referansı doğrulanmamıştır.\n'
      'Relevé des paiements enregistrés dans le POS. Ni bulletin de paie officiel, ni justificatif bancaire, ni autorisation de travail. '
      'La couverture dépend des données synchronisées; les lignes sans identifiant sont reprises telles que fournies. Les références bancaires ne sont pas vérifiées.';
  String method(Object? value) => switch (value) {
    'Havale/EFT' => 'Havale/EFT / Virement',
    'Nakit' => 'Nakit / Espèces',
    _ => 'Karma / Mixte',
  };
  String kind(Json p) => (p['amountCents'] as int) < 0
      ? 'Düzeltme / Correction'
      : p['kind'] == 'Avans' ? 'Avans / Avance' : 'Ücret / Salaire';
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4, margin: const pw.EdgeInsets.all(32), maxPages: 30,
    theme: pw.ThemeData.withFont(base: base, bold: bold),
    footer: (ctx) => pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 9)),
    build: (_) => [
      pw.Text(business, style: pw.TextStyle(font: bold, fontSize: 21, color: ink)),
      pw.Text('ÖDEME GEÇMİŞİ / RELEVÉ DES PAIEMENTS', style: pw.TextStyle(font: bold, fontSize: 15)),
      pw.SizedBox(height: 8),
      if (issuer.isNotEmpty) pw.Text('İşveren / Employeur : $issuer'),
      if (address.isNotEmpty) pw.Text('Adres / Adresse : $address'),
      if (taxOffice.isNotEmpty) pw.Text('Vergi dairesi / Bureau fiscal : $taxOffice'),
      if (taxId.isNotEmpty) pw.Text('Vergi no / Identifiant fiscal : $taxId'),
      pw.Text('Personel / Salarié : $employee'),
      if (employeeIdentity.isNotEmpty) pw.Text('TC/YKN (girilen / déclaré) : $employeeIdentity'),
      pw.Text('Başlık bilgileri kullanıcı tarafından girilmiştir / En-tête saisi par l’utilisateur.', style: const pw.TextStyle(fontSize: 9)),
      pw.Text('Ödeme dönemi / Dates de paiement : $from - $to'),
      pw.Text('Hazırlandı / Établi : $prepared'),
      pw.SizedBox(height: 10),
      pw.Text(note, style: const pw.TextStyle(fontSize: 9)),
      pw.SizedBox(height: 12),
      pw.TableHelper.fromTextArray(
        headers: ['Ödeme / Date', 'Hafta / Semaine', 'Tür / Type', 'Yöntem / Mode', 'Tutar / Montant'],
        data: [for (final p in data.records) [p['paidOn'], p['weekStart'], kind(p), method(p['method']), paymentTry(p['amountCents'] as int)]],
        headerStyle: pw.TextStyle(font: bold, color: PdfColors.white, fontSize: 9),
        headerDecoration: const pw.BoxDecoration(color: ink),
        cellStyle: const pw.TextStyle(fontSize: 9),
        cellPadding: const pw.EdgeInsets.all(5),
      ),
      pw.SizedBox(height: 12),
      pw.Text('Aylık toplamlar / Totaux mensuels', style: pw.TextStyle(font: bold)),
      for (final entry in data.months.entries) pw.Text('${entry.key}: ${paymentTry(entry.value)}'),
      pw.Text('TOPLAM / TOTAL : ${paymentTry(data.total)}', style: pw.TextStyle(font: bold, fontSize: 14)),
      pw.SizedBox(height: 24),
      pw.Text('İşveren kaşe ve imzası / Cachet et signature de l’employeur :'),
      pw.SizedBox(height: 40),
      pw.Text('____________________________________________'),
    ],
  ));
  return doc.save();
}
