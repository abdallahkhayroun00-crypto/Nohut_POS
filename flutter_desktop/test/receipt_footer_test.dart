import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/receipt_layout.dart';
import 'package:qr_flutter/qr_flutter.dart' show QrCode, QrImage, QrErrorCorrectLevel;

const slip = 'NOHUT FALAFEL · HESAP ÖZETİ\n#0001 · Masa · 3\n'
    '1 × Falafel Dürüm · 150,00 ₺\nToplam 150,00 ₺';

// The centered QR's module centres must match the expected payload, including
// the four-module quiet zone. Check actual rendered pixels, not just the URL.
bool hasQr(ReceiptArtwork art, String link, int maxDot) {
  final code = QrImage(QrCode.fromData(data: link, errorCorrectLevel: QrErrorCorrectLevel.M));
  final w = art.width - 48; // default 3 mm safety padding on either side
  final dot = ((w - 8) / (code.moduleCount + 8)).floor().clamp(1, maxDot);
  final size = code.moduleCount * dot;
  final left = 24 + ((w - size) / 2).round();
  bool black(int x, int y) => art.rgba[(y * art.width + x) * 4] < 128;
  for (var y = 4 * dot; y + size + 4 * dot <= art.height; y++) {
    var matched = true;
    for (var r = 0; r < code.moduleCount && matched; r++) {
      for (var c = 0; c < code.moduleCount; c++) {
        if (black(left + c * dot + dot ~/ 2, y + r * dot + dot ~/ 2) != code.isDark(r, c)) {
          matched = false;
          break;
        }
      }
    }
    if (!matched) continue;
    // Confirm quiet areas at the module centres just outside all four edges.
    for (var i = 0; i < code.moduleCount && matched; i++) {
      for (var q = 0; q < 4; q++) {
        final d = q * dot + dot ~/ 2;
        if (black(left + i * dot + dot ~/ 2, y - 1 - d) ||
            black(left + i * dot + dot ~/ 2, y + size + d) ||
            black(left - 1 - d, y + i * dot + dot ~/ 2) ||
            black(left + size + d, y + i * dot + dot ~/ 2)) {
          matched = false;
          break;
        }
      }
    }
    if (matched) return true;
  }
  return false;
}

Uint8List rasterPixels(ReceiptArtwork art) {
  // Decode the actual ESC/POS raster bands back into an RGBA receipt.
  final bytes = escPosReceipt(art);
  final rgba = Uint8List(art.width * art.height * 4)..fillRange(0, art.width * art.height * 4, 255);
  var at = 5, y = 0;
  while (at < bytes.length - 6) {
    final rowBytes = bytes[at + 4] + 256 * bytes[at + 5];
    final rows = bytes[at + 6] + 256 * bytes[at + 7];
    for (var r = 0; r < rows; r++) {
      for (var x = 0; x < art.width; x++) {
        if ((bytes[at + 8 + r * rowBytes + x ~/ 8] & (128 >> (x % 8))) == 0) continue;
        final i = ((y + r) * art.width + x) * 4;
        rgba[i] = rgba[i + 1] = rgba[i + 2] = 0;
      }
    }
    y += rows;
    at += 8 + rows * rowBytes;
  }
  expect(y, art.height);
  return rgba;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('footer links are independent and staff/cancelled slips are excluded', () {
    final both = {'receiptReviewQr': true, 'receiptDirectOrderQr': true};
    final uri = Uri.parse(receiptDirectOrderLink(both, slip)!);
    expect(uri.scheme, 'https');
    expect(uri.host, 'wa.me');
    expect(uri.path, '/905413843314');
    expect(uri.queryParameters['text'], directOrderMessage);
    expect(receiptDirectOrderLink({}, slip), isNull);
    expect(receiptReviewLink({}, slip), googleReviewUrl);
    expect(receiptReviewLink({...both, 'receiptReviewUrl': 'https://example.com/review'}, slip), 'https://example.com/review');
    for (final blocked in ['NOHUT FALAFEL · MESAİ FİŞİ', 'NOHUT FALAFEL · EKİP ÖZETİ', '$slip\n!! İPTAL']) {
      expect(receiptReviewLink(both, blocked), isNull);
      expect(receiptDirectOrderLink(both, blocked), isNull);
    }
  });

  test('four footer combinations render and rasterize the exact intended QR codes', () async {
    final body = FontLoader(NohutBrand.bodyFont)
      ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
      ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
    final heading = FontLoader(NohutBrand.headingFont)
      ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
    await Future.wait([body.load(), heading.load()]);
    final link = receiptDirectOrderLink({'receiptDirectOrderQr': true}, slip)!;
    final heights = <(bool, bool), int>{};
    for (final review in [false, true]) {
      for (final order in [false, true]) {
        final settings = {'receiptReviewQr': review, 'receiptDirectOrderQr': order};
        final art = await renderReceipt(slip, settings: settings);
        heights[(review, order)] = art.height;
        expect(hasQr(art, googleReviewUrl, 10), review);
        expect(hasQr(art, link, 5), order);
        expect(identical(art, await renderReceipt(slip, settings: settings)), isTrue);
        // ReceiptPaper and the Windows spooler call this same pipeline.
        final preview = await renderReceiptParts(slip, settings: settings);
        final print = await renderReceiptParts(slip, settings: {...settings});
        expect(preview.length, print.length);
        for (var i = 0; i < print.length; i++) {
          expect(preview[i].png, orderedEquals(print[i].png));
        }
        final rasters = print.map((p) => ReceiptArtwork(p.png, rasterPixels(p), p.width, p.height));
        expect(rasters.any((p) => hasQr(p, googleReviewUrl, 10)), review);
        expect(rasters.any((p) => hasQr(p, link, 5)), order);
      }
    }
    expect(heights[(true, false)]!, greaterThan(heights[(false, false)]!));
    expect(heights[(false, true)]!, greaterThan(heights[(false, false)]!));
    expect(heights[(true, true)]!, greaterThan(heights[(true, false)]!));
    expect(heights[(true, true)]!, greaterThan(heights[(false, true)]!));
  });
}
