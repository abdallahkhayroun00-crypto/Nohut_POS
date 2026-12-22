import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/receipt_language.dart';
import 'package:nohut_falafel_desktop/receipt_layout.dart';
import 'package:nohut_falafel_desktop/slip_dialog.dart';

const slip = 'NOHUT FALAFEL · HESAP ÖZETİ\nMALİ FİŞ DEĞİLDİR\n#12 · Masa 3\n22.12.2026 14:05\n'
    '2 × Vegan Dürüm · 280,00 ₺\n  2 × 140,00 ₺\n  Çıkar: Domates, Turşu\n  Not: Az acılı\n1 × Ev Limonatası · 60,00 ₺\n'
    'Ara toplam 340,00 ₺\nİndirim %10 -34,00 ₺\nToplam 306,00 ₺\nÖdenen 306,00 ₺\n!! ÖDENDİ\n---\nNakit 306,00 ₺\n  Alınan 400,00 ₺\n  Para üstü 94,00 ₺';
final Json state = {
  'settings': {'printerName': 'XP'},
  'localMenu': [{'id': 51, 'name': 'Vegan Dürüm',
    'displayName': {'tr': 'Vegan Dürüm', 'en': 'Vegan Wrap', 'ar': 'سندويش فلافل نباتي'}}],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Future<void> font(String family, List<String> files) async {
      final l = FontLoader(family);
      for (final f in files) {
        if (File(f).existsSync()) l.addFont(File(f).readAsBytes().then((b) => ByteData.view(Uint8List.fromList(b).buffer)));
      }
      await l.load();
    }
    final arabic = Platform.environment['NOHUT_ARABIC_FONT'] ?? '';
    await font(NohutBrand.bodyFont, ['assets/brand/fonts/Barlow-Regular.ttf', 'assets/brand/fonts/Barlow-Bold.ttf']);
    await font(NohutBrand.headingFont, ['assets/brand/fonts/BreeSerif-Regular.ttf']);
    if (arabic.isNotEmpty) await font('Tahoma', [arabic]);
  });

  test('only known labels and menu names change, Turkish stays as it is', () {
    expect(receiptInLanguage(slip, ReceiptLanguage.tr, state), slip);
    final (language, text) = readReceiptLanguage(receiptInLanguage(slip, ReceiptLanguage.en, state));
    expect(language, ReceiptLanguage.en);
    expect(text, contains('2 × Vegan Wrap · 280,00 ₺'));
    expect(text, contains('1 × Ev Limonatası · 60,00 ₺')); // No translation: Turkish.
    String en(String v) => receiptWord(v, ReceiptLanguage.en);
    expect(en('#12 · Masa 3'), '#12 · Table 3');
    expect(en('Çıkar: '), 'Without: ');
    expect(en('Ara toplam'), 'Subtotal');
    expect(en('Para üstü'), 'Change');
    expect(en('Müşteri: Kartal Masalcı'), 'Guest: Kartal Masalcı');
    expect(receiptWord('Kalan', ReceiptLanguage.ar), 'الباقي');
  });

  test('the review code: every guest slip, not the staff or cancelled ones, own link, off', () {
    const cfg = {'printerName': 'XP'};
    expect(receiptReviewLink(cfg, slip), googleReviewUrl);
    expect(receiptReviewLink(cfg, 'NOHUT FALAFEL · SİPARİŞ FİŞİ\n#4 · Trendyol Go'), googleReviewUrl);
    expect(receiptReviewLink(cfg, 'NOHUT FALAFEL · SİPARİŞ FİŞİ\n#4 · Masa 1\n!! İPTAL'), isNull);
    expect(receiptReviewLink(cfg, 'NOHUT FALAFEL · $staffSlipTitle\n@Test'), isNull);
    expect(receiptReviewLink(cfg, 'NOHUT FALAFEL · $staffTeamSlipTitle\n'), isNull);
    expect(receiptReviewLink({'receiptReviewQr': false}, slip), isNull);
    expect(receiptReviewLink({'receiptReviewUrl': 'https://g.page/r/x/review'}, slip), 'https://g.page/r/x/review');
    expect(receiptReviewLink({'receiptReviewUrl': 'javascript:1'}, slip), googleReviewUrl);
  });

  testWidgets('draws all three languages, with the code', (tester) async {
    final dir = Platform.environment['NOHUT_RENDER_DIR'];
    final plain = (await tester.runAsync(() => renderReceipt(slip, settings: {'receiptReviewQr': false})))!;
    for (final l in ReceiptLanguage.values) {
      final art = (await tester.runAsync(() => renderReceipt(receiptInLanguage(slip, l, state), settings: state['settings'] as Map)))!;
      expect(art.height, greaterThan(plain.height + 200));
      if (dir != null) File('$dir/fis-${l.name}.png').writeAsBytesSync(art.png);
    }
  });

  testWidgets('the dialog returns the slip in the chosen language', (tester) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? out;
    await tester.pumpWidget(MaterialApp(theme: NohutBrand.theme(), home: Builder(builder: (context) => Scaffold(
      body: TextButton(onPressed: () async => out = await askSlip(context, title: 'Hesap', note: 'Not', text: slip, state: state),
        child: const Text('aç'))))));
    await tester.tap(find.text('aç'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('receipt-language-en')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Yazdır'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(readReceiptLanguage(out!).$1, ReceiptLanguage.en);
  });
}
