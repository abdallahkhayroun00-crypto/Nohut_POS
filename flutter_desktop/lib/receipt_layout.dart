import 'dart:math' as math;
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart' show QrCode, QrErrorCorrectLevel, QrImage;

import 'brand.dart';
import 'receipt_language.dart';
import 'staff_slip_art.dart';

/// One offline artwork is used by preview, Windows and ESC/POS.
class ReceiptArtwork {
  const ReceiptArtwork(this.png, this.rgba, this.width, this.height);
  final Uint8List png, rgba;
  final int width, height;
}

class ReceiptDimensions {
  ReceiptDimensions(Map? settings)
    : paper = (settings?['paperWidthMm'] as num? ?? 57).toDouble(),
      width = (settings?['printableWidthMm'] as num? ?? 48).toDouble(),
      margin = (settings?['receiptMarginMm'] as num? ?? 4).toDouble(),
      offset = (settings?['receiptOffsetMm'] as num? ?? 0).toDouble(),
      logo = (settings?['receiptLogoMm'] as num? ?? 18).toDouble(),
      side = (settings?['receiptSidePaddingMm'] as num? ?? 3).toDouble() {
    if (![paper, width, margin, offset, logo, side].every((v) => v.isFinite) ||
        side < 0 ||
        side > 8 ||
        width - 2 * side < 28 ||
        paper < 40 ||
        paper > 80 ||
        width < 30 ||
        width > 48 ||
        width > paper ||
        margin < 2 ||
        margin > 10 ||
        offset.abs() > 10 ||
        logo < 10 ||
        logo > 25 ||
        (paper - width) / 2 + offset < 0 ||
        (paper - width) / 2 + offset + width > paper) {
      throw const FormatException(
        'XP-237B: baskı 30–48 mm olmalı, kağıda sığmalı; sol/sağ boşluk 0–8 mm',
      );
    }
  }
  final double paper, width, margin, offset, logo;

  /// White space kept inside the print width on the left and right, so text
  /// never runs to the paper edge (57 mm rolls, XP-237B 48 mm head).
  final double side;
  int get dots => (width * 8).round();
}

/// Titles of the slips for staff, not guests (staff_slip.dart).
const staffSlipTitle = 'MESAİ FİŞİ', staffTeamSlipTitle = 'EKİP ÖZETİ';

List<String> receiptBody(String text) => text.split('\n').where((line) {
  final normal = line
      .toUpperCase()
      .replaceAll('İ', 'I')
      .replaceAll('Ş', 'S')
      .replaceAll('Ğ', 'G');
  return !normal.startsWith('NOHUT FALAFEL') &&
      !normal.startsWith('MALI FIS DEGILDIR') &&
      normal.trim() != 'AFIYET OLSUN!';
}).toList();

/// The slip title comes from the first line ("NOHUT FALAFEL · MUTFAK").
String receiptTitle(String text) {
  final first = text.split('\n').first.trim();
  const prefix = 'NOHUT FALAFEL · ';
  if (first.startsWith(prefix) && first.length > prefix.length) {
    return first.substring(prefix.length);
  }
  return 'HESAP ÖZETİ';
}

final _priced = RegExp(r'^(\d+) × (.*?) · (-?[\d.,]+ ₺)$');
final _plainItem = RegExp(r'^(\d+) × (.+)$');
final _total = RegExp(r'^(Toplam|Net tahsilat|Ödenen|Kalan) (-?[\d.,]+ ₺)$');
final _amountRow = RegExp(r'^(.*\S) (-?[\d.,]+ ₺)$');
final _deliveryInfo = RegExp(r'^(Kurye|Tel|Adres): (.+)$');

/// Nohut Falafel on Google Maps, the owner's own share link (2026-12-22).
const googleReviewUrl = 'https://maps.app.goo.gl/q3GJZfhSuJXXo8o87';

/// The address in the code under every slip (owner 2026-12-22), or null when
/// it is switched off. Slips for the staff and cancelled orders have none.
String? receiptReviewLink(Map? settings, String text) {
  if (settings == null || settings['receiptReviewQr'] == false) return null;
  final title = receiptTitle(readReceiptLanguage(text).$2);
  if (title == staffSlipTitle || title == staffTeamSlipTitle || text.contains('\n!! İPTAL')) return null;
  final own = '${settings['receiptReviewUrl'] ?? ''}'.trim();
  return isReviewLink(own) ? own : googleReviewUrl;
}

const directOrderPhone = '0541 384 33 14';
const directOrderNumber = '905413843314';
const directOrderMessage = 'Merhaba, Nohut Falafel’den sipariş vermek istiyorum.';

/// Opt-in on existing installations; the Google setting remains independent.
String? receiptDirectOrderLink(Map? settings, String text) {
  if (settings?['receiptDirectOrderQr'] != true) return null;
  final title = receiptTitle(readReceiptLanguage(text).$2);
  if (title == staffSlipTitle || title == staffTeamSlipTitle || text.contains('\n!! İPTAL')) return null;
  return Uri.https('wa.me', '/$directOrderNumber', {'text': directOrderMessage}).toString();
}

bool isReviewLink(String value) {
  final u = Uri.tryParse(value);
  return u != null && u.scheme == 'https' && u.host.contains('.') && value.length <= 300;
}

String? _cachedKey;
Future<ReceiptArtwork>? _cachedArtwork;
Future<ReceiptArtwork> renderReceipt(String text, {Map? settings}) {
  final cfg = ReceiptDimensions(settings);
  final key = jsonEncode([
    text,
    cfg.paper,
    cfg.width,
    cfg.margin,
    cfg.offset,
    cfg.logo,
    cfg.side,
    receiptReviewLink(settings, text),
    receiptDirectOrderLink(settings, text),
  ]);
  if (key != _cachedKey || _cachedArtwork == null) {
    _cachedKey = key;
    _cachedArtwork = _renderReceipt(text, settings: settings);
  }
  return _cachedArtwork!;
}

Future<ReceiptArtwork> _renderReceipt(String marked, {Map? settings}) async {
  final cfg = ReceiptDimensions(settings);
  final (language, text) = readReceiptLanguage(marked);
  final rtl = language == ReceiptLanguage.ar;
  final direction = rtl ? TextDirection.rtl : TextDirection.ltr;
  // Numbers and prices keep their order inside Arabic lines.
  String t(String value) {
    final word = receiptWord(value, language);
    return !rtl ? word : word.replaceAllMapped(
      RegExp(r'[-#%]?\d[\d.,:/-]*(?: ₺)?'), (m) => '\u2066${m[0]}\u2069');
  }
  TextAlign side_(TextAlign align) => !rtl ? align : switch (align) {
    TextAlign.left => TextAlign.right, TextAlign.right => TextAlign.left, _ => align };
  final logoData = await rootBundle.load(
    'assets/printing/nohut-receipt-logo.png',
  );
  final codec = await ui.instantiateImageCodec(
    logoData.buffer.asUint8List(logoData.offsetInBytes, logoData.lengthInBytes),
  );
  final logo = (await codec.getNextFrame()).image;
  final recorder = ui.PictureRecorder();
  // Build on a separate recorder so the final white background has exact height.
  final drawing = Canvas(recorder);
  final side = cfg.side * 8;
  // Everything is drawn inside the left/right safety margins.
  final w = cfg.dots - 2 * side, gap = cfg.margin * 8;
  drawing.translate(side, 0);
  var y = gap;
  if (const {staffSlipTitle, staffTeamSlipTitle}.contains(receiptTitle(text))) {
    y = drawStaffSlip(drawing, logo, text, w, y) + gap;
    logo.dispose();
    codec.dispose();
    return _receiptImage(recorder, y, cfg);
  }
  TextPainter painter(
    String value,
    double width, {
    double size = 23,
    bool bold = false,
    bool heading = false,
    TextAlign align = TextAlign.left,
  }) => TextPainter(
    text: TextSpan(
      text: t(value),
      style: TextStyle(
        color: Colors.black,
        fontFamily: heading ? NohutBrand.headingFont : NohutBrand.bodyFont,
        fontFamilyFallback: const ['Segoe UI', 'Tahoma'],
        fontSize: size,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        height: 1.16,
      ),
    ),
    textDirection: direction,
    textAlign: side_(align),
  )..layout(minWidth: width, maxWidth: width);
  void line(
    String value, {
    double size = 23,
    bool bold = false,
    bool heading = false,
    TextAlign align = TextAlign.left,
  }) {
    final p = painter(
      value,
      w,
      size: size,
      bold: bold,
      heading: heading,
      align: align,
    );
    p.paint(drawing, Offset(0, y));
    y += p.height + 7;
    p.dispose();
  }

  void rule() {
    y += 7;
    drawing.drawLine(
      Offset(0, y),
      Offset(w, y),
      Paint()
        ..color = Colors.black
        ..strokeWidth = 1,
    );
    y += 13;
  }

  final ink = Paint()..color = Colors.black;
  TextPainter rich(
    List<(String, bool)> parts,
    double width, {
    double size = 22,
    TextAlign align = TextAlign.left,
    Color color = Colors.black,
    bool heading = false,
  }) => TextPainter(
    text: TextSpan(
      style: TextStyle(
        color: color,
        fontFamily: heading ? NohutBrand.headingFont : NohutBrand.bodyFont,
        fontFamilyFallback: const ['Segoe UI', 'Tahoma'],
        fontSize: size,
        height: 1.16,
      ),
      children: [
        for (final (value, bold) in parts)
          TextSpan(
            text: t(value),
            style: TextStyle(
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
      ],
    ),
    textDirection: direction,
    textAlign: side_(align),
  )..layout(minWidth: width, maxWidth: width);
  // Arabic slips are the mirror image: names on the right, prices left.
  double put(TextPainter p, double x) {
    p.paint(drawing, Offset(rtl ? w - x - p.width : x, y));
    final h = p.height;
    p.dispose();
    return h;
  }

  void dashed() {
    y += 6;
    for (var x = 0.0; x < w; x += 12) {
      drawing.drawRect(Rect.fromLTWH(x, y, 6, 2), ink);
    }
    y += 14;
  }

  // Black band with white text (İPTAL / EK SİPARİŞ) or an outlined stamp
  // (ÖDENDİ): both survive the 1-bit ESC/POS threshold.
  void banner(String value) {
    final filled = value != 'ÖDENDİ';
    final p = rich(
      [(value, true)],
      w - 24,
      size: 28,
      align: TextAlign.center,
      color: filled ? Colors.white : Colors.black,
    );
    final box = Rect.fromLTWH(0, y + 4, w, p.height + 16);
    if (filled) {
      drawing.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(6)), ink);
    } else {
      drawing.drawRRect(
        RRect.fromRectAndRadius(box.deflate(1.5), const Radius.circular(6)),
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }
    p.paint(drawing, Offset(12, y + 12));
    p.dispose();
    y = box.bottom + 10;
  }

  // "Çıkar: Domates" → bold label, regular value.
  List<(String, bool)> labelled(String value) {
    final m = RegExp(r'^(Çıkar|Ekstra|Not|Neden|NOT):\s*(.*)$').firstMatch(value);
    if (m == null) return [(value, false)];
    return [('${m[1]}: ', true), (m[2]!, m[1] == 'Çıkar')];
  }

  final logoSize = cfg.logo * 8;
  drawing.drawImageRect(
    logo,
    Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
    Rect.fromLTWH((w - logoSize) / 2, y, logoSize, logoSize),
    Paint()..filterQuality = FilterQuality.high,
  );
  y += logoSize + 14;
  line(receiptTitle(text), size: 29, heading: true, align: TextAlign.center);
  rule();
  var header = true, first = true, infoBlock = false;
  for (final raw in receiptBody(text)) {
    if (raw.trim().isEmpty) continue;
    final priced = _priced.firstMatch(raw),
        total = _total.firstMatch(raw),
        amount = _amountRow.firstMatch(raw),
        plainItem = _plainItem.firstMatch(raw);
    final detail = raw.startsWith('  ');
    if (header &&
        (priced != null ||
            total != null ||
            amount != null ||
            plainItem != null ||
            detail ||
            raw == '---' ||
            raw.startsWith('Not:'))) {
      header = false;
      rule();
    }
    if (header) {
      if (raw.startsWith('!! ')) {
        banner(raw.substring(3));
      } else if (first && raw.startsWith('#')) {
        final split = raw.indexOf(' · ');
        final number = split < 0 ? raw : raw.substring(0, split);
        y += put(
          rich([(number, false)], w, size: 54, heading: true,
              align: TextAlign.center),
          0,
        );
        if (split >= 0) {
          y += put(
            rich([(raw.substring(split + 3), true)], w, size: 30,
                align: TextAlign.center),
            0,
          ) + 6;
        }
      } else if (_deliveryInfo.firstMatch(raw) case final info?) {
        // Delivery block (Trendyol GO): compact, left-aligned, the label in
        // its own column so a long address wraps under itself.
        if (!infoBlock) y += 6;
        infoBlock = true;
        const labelWidth = 72.0;
        final l = rich([('${info[1]}:', true)], labelWidth, size: 21),
            r = rich([(info[2]!, false)], w - labelWidth, size: 21);
        final h = math.max(l.height, r.height);
        put(l, 0);
        put(r, labelWidth);
        y += h + 3;
      } else {
        y += put(rich([(raw, false)], w, size: 21, align: TextAlign.center),
            0) + 4;
      }
      first = false;
      continue;
    }
    first = false;
    if (raw.startsWith('!! ')) {
      banner(raw.substring(3));
    } else if (raw == '---') {
      dashed();
    } else if (priced != null) {
      y += 6;
      final qty = rich([('${priced[1]}×', true)], 44, size: 25),
          name = rich([(priced[2]!, true)], w - 44 - 120, size: 25),
          price = rich([(priced[3]!, false)], 116, size: 22,
              align: TextAlign.right);
      final h = math.max(qty.height, math.max(name.height, price.height));
      put(qty, 0);
      put(name, 44);
      put(price, w - 116);
      y += h + 4;
    } else if (plainItem != null && !detail) {
      y += 6;
      final qty = rich([('${plainItem[1]}×', true)], 44, size: 25),
          name = rich([(plainItem[2]!, true)], w - 44, size: 25);
      final h = math.max(qty.height, name.height);
      put(qty, 0);
      put(name, 44);
      y += h + 4;
    } else if (detail) {
      final value = raw.trim();
      final unit = RegExp(r'^\d+ × -?[\d.,]+ ₺$').hasMatch(value);
      y += put(
        rich(labelled(value), w - 44, size: unit ? 19 : 22),
        44,
      ) + 3;
    } else if (raw.startsWith('Not:')) {
      y += 8;
      final p = rich(labelled('NOT: ${raw.substring(4).trim()}'), w - 20,
          size: 24);
      final box = Rect.fromLTWH(0, y, w, p.height + 16);
      drawing.drawRRect(
        RRect.fromRectAndRadius(box.deflate(1), const Radius.circular(6)),
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      p.paint(drawing, Offset(10, y + 8));
      p.dispose();
      y = box.bottom + 8;
    } else if (total != null) {
      final isTotal = total[1] == 'Toplam';
      if (isTotal) rule();
      final label = switch (total[1]) {
        'Toplam' => 'TOPLAM',
        'Net tahsilat' => 'Ödenen',
        final other => other!,
      };
      final strong = isTotal || total[1] == 'Kalan';
      final size = isTotal ? 32.0 : strong ? 26.0 : 23.0;
      final l = rich([(label, strong)], w * .44, size: size),
          r = rich([(total[2]!, strong)], w * .56, size: size,
              align: TextAlign.right);
      final h = math.max(l.height, r.height);
      put(l, 0);
      put(r, w * .44);
      y += h + 8;
    } else if (amount != null) {
      final l = rich([(amount[1]!, false)], w - 130, size: 22),
          r = rich([(amount[2]!, true)], 126, size: 22,
              align: TextAlign.right);
      final h = math.max(l.height, r.height);
      put(l, 0);
      put(r, w - 126);
      y += h + 6;
    } else {
      y += put(rich(labelled(raw), w, size: 21), 0) + 5;
    }
    if (y > 15000)
      throw const FormatException('Fiş çok uzun; daha kısa hesap dökümü seçin');
  }
  rule();
  line('Afiyet olsun!', size: 30, heading: true, align: TextAlign.center);
  line('Nohut Falafel', size: 22, align: TextAlign.center);
  line('MALİ FİŞ DEĞİLDİR', size: 17, align: TextAlign.center);
  if (receiptReviewLink(settings, marked) case final link?) {
    final code = QrImage(QrCode.fromData(data: link, errorCorrectLevel: QrErrorCorrectLevel.M));
    // Whole printer dots per square, or a phone cannot read it. Four empty
    // squares stay around it inside the frame.
    final dot = ((w - 8) / (code.moduleCount + 8)).floor().clamp(1, 10);
    final size = (code.moduleCount * dot).toDouble(), left = ((w - size) / 2).roundToDouble();
    // Preserve the five-star review invitation and frame, with a white
    // background to reduce thermal ink coverage.
    y = (y + 16).roundToDouble();
    final top = y;
    final head = rich([('Bizi Google’da değerlendirin', false)], w - 24, size: 33, heading: true,
        align: TextAlign.center);
    final band = (head.height + 62).roundToDouble();
    final star = Paint()..color = Colors.black;
    for (var i = 0; i < 5; i++) {
      final cx = w / 2 + (i - 2) * 38, cy = top + 28;
      final path = Path();
      for (var k = 0; k < 10; k++) {
        final r = k.isEven ? 16.0 : 6.6, a = -math.pi / 2 + k * math.pi / 5;
        final px = cx + r * math.cos(a), py = cy + r * math.sin(a);
        k == 0 ? path.moveTo(px, py) : path.lineTo(px, py);
      }
      drawing.drawPath(path..close(), star);
    }
    y = top + 50;
    put(head, 12);
    y = (top + band + 4 * dot).roundToDouble();
    final square = Paint()..color = Colors.black..isAntiAlias = false;
    for (var row = 0; row < code.moduleCount; row++) {
      for (var col = 0; col < code.moduleCount; col++) {
        if (code.isDark(row, col)) {
          drawing.drawRect(Rect.fromLTWH(left + col * dot, y + row * dot, dot.toDouble(), dot.toDouble()), square);
        }
      }
    }
    y += size + 4 * dot;
    y += put(rich([('Kamerayla okutun, bir dakika sürer', true)], w - 16, size: 21, align: TextAlign.center), 8) + 12;
    drawing.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(1.5, top + 1.5, w - 1.5, y), const Radius.circular(12)),
        Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 3);
    y += 4;
  }
  if (receiptDirectOrderLink(settings, marked) case final link?) {
    final code = QrImage(QrCode.fromData(data: link, errorCorrectLevel: QrErrorCorrectLevel.M));
    final dot = ((w - 8) / (code.moduleCount + 8)).floor().clamp(1, 5);
    final size = (code.moduleCount * dot).toDouble();
    final left = ((w - size) / 2).roundToDouble();
    y = (y + 16).roundToDouble();
    final top = y;
    y += 14;
    y += put(rich([('DOĞRUDAN SİPARİŞ', true)], w - 24, size: 26,
        align: TextAlign.center), 12) + 6;
    y += put(rich([('Bir sonraki siparişinizi arayarak veya WhatsApp’tan verebilirsiniz.', false)],
        w - 24, size: 21, align: TextAlign.center), 12);
    // Four fully white modules on all sides; no logo or decoration over QR.
    y = (y + 4 * dot).ceilToDouble();
    final square = Paint()..color = Colors.black..isAntiAlias = false;
    for (var row = 0; row < code.moduleCount; row++) {
      for (var col = 0; col < code.moduleCount; col++) {
        if (code.isDark(row, col)) {
          drawing.drawRect(Rect.fromLTWH(left + col * dot, y + row * dot,
              dot.toDouble(), dot.toDouble()), square);
        }
      }
    }
    y += size + 4 * dot;
    y += put(rich([(directOrderPhone, true)], w - 24, size: 30,
        align: TextAlign.center), 12) + 10;
    drawing.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(1.5, top + 1.5, w - 1.5, y), const Radius.circular(8)),
        Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 2);
    y += 4;
  }
  y += gap;
  logo.dispose();
  codec.dispose();
  return _receiptImage(recorder, y, cfg);
}

/// The finished drawing on white paper of exactly its height.
Future<ReceiptArtwork> _receiptImage(ui.PictureRecorder recorder, double y, ReceiptDimensions cfg) async {
  final picture = recorder.endRecording();
  final finalRecorder = ui.PictureRecorder(),
      finalCanvas = Canvas(finalRecorder);
  finalCanvas.drawRect(
    Rect.fromLTWH(0, 0, cfg.dots.toDouble(), y.ceilToDouble()),
    Paint()..color = Colors.white,
  );
  finalCanvas.drawPicture(picture);
  final finalPicture = finalRecorder.endRecording();
  final image = await finalPicture.toImage(cfg.dots, y.ceil());
  final png = await image.toByteData(format: ui.ImageByteFormat.png),
      rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (png == null || rgba == null)
    throw const FormatException('Fiş görseli oluşturulamadı');
  final result = ReceiptArtwork(
    png.buffer.asUint8List(),
    rgba.buffer.asUint8List(),
    cfg.dots,
    y.ceil(),
  );
  image.dispose();
  picture.dispose();
  finalPicture.dispose();
  return result;
}

/// Raster bands avoid label page-height limits and printer buffer-sized images.
Uint8List escPosReceipt(ReceiptArtwork art, {int bandHeight = 128}) {
  if (art.width < 1 ||
      art.width > 384 ||
      art.height < 1 ||
      art.height > 16000 ||
      bandHeight < 1 ||
      bandHeight > 256 ||
      art.rgba.length != art.width * art.height * 4)
    throw const FormatException('Geçersiz fiş rasteri');
  final out = BytesBuilder()..add([27, 64, 27, 97, 1]);
  final rowBytes = (art.width + 7) ~/ 8;
  for (var top = 0; top < art.height; top += bandHeight) {
    final h = math.min(bandHeight, art.height - top),
        data = Uint8List(rowBytes * h);
    for (var y = 0; y < h; y++)
      for (var x = 0; x < art.width; x++) {
        final i = ((top + y) * art.width + x) * 4;
        final luminance =
            (art.rgba[i] * 299 +
                art.rgba[i + 1] * 587 +
                art.rgba[i + 2] * 114) ~/
            1000;
        if (art.rgba[i + 3] > 127 && luminance < 170)
          data[y * rowBytes + x ~/ 8] |= 128 >> (x % 8);
      }
    out.add([29, 118, 48, 0, rowBytes & 255, rowBytes >> 8, h & 255, h >> 8]);
    out.add(data);
  }
  out.add([27, 100, 3, 27, 97, 0]);
  return out.takeBytes();
}

/// Long-slip splitting (owner request 2026-12-17): some Windows receipt
/// drivers refuse a page longer than their maximum paper length, so a long
/// fiş never came out. When enabled (default), a slip taller than
/// [ReceiptSplit.maxPartMm] is printed as 2 or more consecutive parts. Cuts
/// fall only on blank rows between lines; the slip itself is not redrawn.
class ReceiptSplit {
  ReceiptSplit(Map? settings)
    : enabled = settings?['receiptSplitLong'] != false,
      maxPartMm = (settings?['receiptMaxPartMm'] as num? ?? defaultMaxPartMm)
          .toDouble(),
      topLeadMm = settings?['receiptTransport'] == 'escpos' ? 0
          : (settings?['receiptTopLeadMm'] as num? ?? defaultTopLeadMm).toDouble() {
    if (!topLeadMm.isFinite || topLeadMm < 0 || topLeadMm > maxTopLeadMm) {
      throw const FormatException('Üst boşluk 0–30 mm olmalı');
    }
    if (!maxPartMm.isFinite || maxPartMm < minMm || maxPartMm > maxMm) {
      throw const FormatException(
        'Fiş parça uzunluğu 80–1000 mm olmalı',
      );
    }
  }
  static const double defaultMaxPartMm = 200, minMm = 80, maxMm = 1000;
  /// The first [topLeadMm] of a split slip never reach the paper: on the
  /// owner's photo of 2026-12-22 (XP-237B, Windows driver) the 4 mm margin and
  /// about 10 mm of the logo are missing while short slips are whole. That much
  /// blank paper goes before a split slip. On 2026-12-24 the second part lost
  /// its first line the same way, so it has the mark and a shorter blank start.
  static const double defaultTopLeadMm = 14, maxTopLeadMm = 30;
  final bool enabled;
  final double maxPartMm, topLeadMm;
  int get topLeadDots => (topLeadMm * 8).round();
  int get maxDots => (maxPartMm * 8).floor();
}

bool _blankRow(ReceiptArtwork art, int y) {
  for (var x = 0; x < art.width; x++) {
    final i = (y * art.width + x) * 4;
    final luminance =
        (art.rgba[i] * 299 + art.rgba[i + 1] * 587 + art.rgba[i + 2] * 114) ~/
        1000;
    if (art.rgba[i + 3] > 127 && luminance < 170) return false;
  }
  return true;
}

/// Row ranges `[start, end)` of [art] for each part. Pure, for tests.
/// [leadDots] is the blank start of every part when there is more than one.
/// The cut goes to the widest blank strip (between two sections, not between
/// two lines of one product) unless that would need one more part.
List<(int, int)> receiptCuts(ReceiptArtwork art, int maxDots, int gapDots, {int leadDots = 0}) {
  if (art.height <= maxDots) return [(0, art.height)];
  final lowest = _cuts(art, maxDots, gapDots, leadDots, widest: false);
  final widest = _cuts(art, maxDots, gapDots, leadDots, widest: true);
  return widest.length > lowest.length ? lowest : widest;
}

/// Blank rows above part [index] of a split slip. The parts after the first
/// start with 9 mm less: on the owner's photo of 2026-12-24 18:01 the mark on
/// their first row and all 14 mm under it are on the paper, nothing is lost
/// once that mark is there, and the slip had 2 cm holes between its sections.
int _partTop(int index, int gapDots, int leadDots) =>
    index == 0 ? leadDots : math.max(gapDots, leadDots - 72);

List<(int, int)> _cuts(ReceiptArtwork art, int maxDots, int gapDots, int leadDots, {required bool widest}) {
  final cuts = <(int, int)>[];
  var start = 0;
  while (true) {
    final header = _partTop(cuts.length, gapDots, leadDots);
    if (start > 0 && art.height - start + header <= maxDots) {
      cuts.add((start, art.height));
      return cuts;
    }
    final limit = start + maxDots - header - gapDots;
    if (limit - start < 64) throw const FormatException('Fiş bölünemedi');
    // Cut in the middle of a blank run (≥ 1 mm) in the lower half of the part,
    // so no text line is sliced. Only when that half is one solid block (the
    // review card) the cut goes above it, so its QR stays whole.
    final half = start + (limit - start) ~/ 2;
    var end = limit, best = 7, run = 0;
    for (var y = math.min(limit, art.height) - 1; y > start + 64; y--) {
      if (y <= half && end != limit && run == 0) break;
      run = _blankRow(art, y) ? run + 1 : 0;
      if (run > best) {
        end = y + run ~/ 2;
        if (!widest || y <= half) break;
        best = run;
      }
    }
    cuts.add((start, end));
    start = end;
  }
}

/// The exact same rendered pages are consumed by the paper preview and spooler.
Future<List<ReceiptArtwork>> renderReceiptParts(String text, {Map? settings}) async {
  final snapshot = settings == null ? null : Map.of(settings);
  return splitReceipt(await renderReceipt(text, settings: snapshot), settings: snapshot);
}

/// [art] split for printing; a single-element list when it fits or the owner
/// turned splitting off.
Future<List<ReceiptArtwork>> splitReceipt(
  ReceiptArtwork art, {
  Map? settings,
}) async {
  final split = ReceiptSplit(settings);
  if (!split.enabled || art.height <= split.maxDots) return [art];
  final gap = (ReceiptDimensions(settings).margin * 8).round();
  final cuts = receiptCuts(art, split.maxDots, gap, leadDots: split.topLeadDots);
  if (cuts.length == 1) return [art];
  final codec = await ui.instantiateImageCodec(art.png);
  final source = (await codec.getNextFrame()).image;
  final parts = <ReceiptArtwork>[];
  try {
    for (var i = 0; i < cuts.length; i++) {
      final (top, bottom) = cuts[i];
      final last = i == cuts.length - 1;
      final lead = _partTop(i, gap, split.topLeadDots);
      final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
      final height =
          lead +
          (bottom - top) +
          (last ? 0 : gap);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, art.width.toDouble(), height.toDouble()),
        Paint()..color = Colors.white,
      );
      // No "Devam 1/2" lines (owner 2026-12-22): the parts follow each other.
      final y = lead.toDouble();
      // A tiny mark on the first row, so a driver that skips blank rows at the
      // top of a page still feeds the lead.
      if (split.topLeadDots > 0) {
        canvas.drawRect(Rect.fromLTWH(art.width / 2 - 4, 0, 8, 2), Paint()..color = Colors.black);
      }
      canvas.drawImageRect(
        source,
        Rect.fromLTWH(0, top.toDouble(), art.width.toDouble(),
            (bottom - top).toDouble()),
        Rect.fromLTWH(0, y, art.width.toDouble(), (bottom - top).toDouble()),
        Paint()..filterQuality = FilterQuality.none,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(art.width, height);
      final png = await image.toByteData(format: ui.ImageByteFormat.png),
          rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      picture.dispose();
      if (png == null || rgba == null) {
        throw const FormatException('Fiş görseli oluşturulamadı');
      }
      parts.add(ReceiptArtwork(png.buffer.asUint8List(),
          rgba.buffer.asUint8List(), art.width, height));
    }
  } finally {
    source.dispose();
    codec.dispose();
  }
  return parts;
}

