/// How the staff slips look on paper (owner 2026-12-24, "Şekil 2"): logo and
/// name side by side, the amount in a black box, four tiles, seven bars for
/// every week, then what was received and what was bought for the shop.
///
/// The text of staff_slip.dart, line by line after the title:
///   `@name`, `~small line`, `~*bold line`      head, next to the logo
///   `=LABEL⇥value`                             the black box
///   `[]label⇥value⇥note`                       a tile, two beside each other
///   `##title⇥right`                            a section with a line under it
///   `||Pzt⇥minutes⇥10:00–18:00⇥…`              one day; seven make a week
///   `left⇥right`                               a row, a cell with `*` is bold
///   anything else                              a small note
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'brand.dart';

/// Draws the slip from [y] on, [w] dots wide, and returns where it ends.
double drawStaffSlip(Canvas canvas, ui.Image logo, String text, double w, double y) {
  final ink = Paint()..color = Colors.black;
  final frame = Paint()..color = Colors.black..style = PaintingStyle.stroke..strokeWidth = 2.5;

  /// One text; [fit] makes a single line smaller until it fits [width].
  TextPainter write(String value, double width, {double size = 21, bool bold = false, bool heading = false,
      TextAlign align = TextAlign.left, Color color = Colors.black, bool fit = false, double spacing = 0}) {
    TextPainter make(double s) => TextPainter(textDirection: TextDirection.ltr, textAlign: align, maxLines: fit ? 1 : null,
      text: TextSpan(text: value, style: TextStyle(color: color, fontSize: s, height: 1.18, letterSpacing: spacing,
        fontFamily: heading ? NohutBrand.headingFont : NohutBrand.bodyFont,
        fontFamilyFallback: const ['Segoe UI', 'Tahoma'], fontWeight: bold ? FontWeight.w700 : FontWeight.w400)));
    var s = size;
    if (fit) {
      final p = make(size)..layout();
      if (p.width > width) s = math.max(9, size * width / p.width * .985);
      p.dispose();
    }
    return make(s)..layout(minWidth: width, maxWidth: width);
  }
  double put(TextPainter p, double x, double top) {
    p.paint(canvas, Offset(x, top));
    final h = p.height;
    p.dispose();
    return h;
  }
  double wide(String value, double size, {bool bold = false, bool heading = false}) {
    final p = TextPainter(textDirection: TextDirection.ltr, text: TextSpan(text: value, style: TextStyle(fontSize: size,
      fontFamily: heading ? NohutBrand.headingFont : NohutBrand.bodyFont, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)))..layout();
    final width = p.width;
    p.dispose();
    return width;
  }

  final lines = [for (final l in text.split('\n').skip(1)) if (l.trim().isNotEmpty) l];
  final head = lines.takeWhile((l) => l.startsWith('@') || l.startsWith('~')).toList();
  const logoSize = 92.0, headX = logoSize + 14;
  final parts = [for (final l in head)
    l.startsWith('@') ? write(l.substring(1), w - headX, size: 31, heading: true)
      : l.startsWith('~*') ? write(l.substring(2), w - headX, bold: true, fit: true)
      : write(l.substring(1), w - headX, fit: true)];
  final headHeight = parts.fold(0.0, (n, p) => n + p.height), top = y;
  final block = math.max(logoSize, headHeight);
  canvas.drawImageRect(logo, Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
    Rect.fromLTWH(0, top + (block - logoSize) / 2, logoSize, logoSize), Paint()..filterQuality = FilterQuality.high);
  var at = top + (block - headHeight) / 2;
  for (final p in parts) { at += put(p, headX, at); }
  y = top + block + 14;

  final body = lines.skip(head.length).toList();
  for (var i = 0; i < body.length; i++) {
    final raw = body[i];
    if (raw.startsWith('=')) {
      final cells = raw.substring(1).split('\t');
      final label = write(cells.first, w - 24, size: 20, bold: true, spacing: 3, align: TextAlign.center, color: Colors.white, fit: true),
          value = write(cells.last, w - 24, size: 48, bold: true, align: TextAlign.center, color: Colors.white, fit: true);
      final h = 20 + label.height + value.height;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, y, w, h), const Radius.circular(12)), ink);
      final next = y + 10 + put(label, 12, y + 10);
      put(value, 12, next);
      y += h + 12;
    } else if (raw.startsWith('[]')) {
      final pair = [raw, if (i + 1 < body.length && body[i + 1].startsWith('[]')) body[++i]];
      const gap = 8.0;
      final box = (w - gap * (pair.length - 1)) / pair.length;
      var h = 0.0;
      for (final (n, tile) in pair.indexed) {
        final cells = tile.substring(2).split('\t'), x = n * (box + gap) + 12;
        var down = y + 8;
        down += put(write(cells[0], box - 22, size: 17, fit: true), x, down);
        down += put(write(cells[1], box - 22, size: 26, bold: true, fit: true), x, down);
        if (cells.length > 2) down += put(write(cells[2], box - 22, size: 17, fit: true), x, down);
        h = math.max(h, down + 8 - y);
      }
      for (var n = 0; n < pair.length; n++) {
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(n * (box + gap), y, box, h).deflate(1.25), const Radius.circular(10)), frame);
      }
      y += h + gap;
    } else if (raw.startsWith('##')) {
      final cells = raw.substring(2).split('\t');
      y += 12;
      if (cells.length == 1) {
        y += put(write(cells.first, w, size: 23, heading: true), 0, y);
      } else {
        // The hours and the state always stay whole; a long title gives way.
        final right = math.min(wide(cells[1], 18, bold: true) + 2, w * .62);
        final a = write(cells.first, w - right - 10, size: 23, heading: true, fit: true),
            b = write(cells[1], right, size: 18, bold: true, align: TextAlign.right, fit: true);
        final h = math.max(a.height, b.height);
        put(b, w - right, y + h - b.height - 1);
        put(a, 0, y + h - a.height);
        y += h;
      }
      canvas.drawRect(Rect.fromLTWH(0, y + 2, w, 3), ink);
      y += 13;
    } else if (raw.startsWith('||')) {
      final days = [raw.substring(2).split('\t')];
      while (i + 1 < body.length && body[i + 1].startsWith('||') && days.length < 7) {
        days.add(body[++i].substring(2).split('\t'));
      }
      const gap = 5.0, high = 62.0;
      final box = (w - gap * (days.length - 1)) / days.length;
      final most = [for (final d in days) int.parse(d[1])].fold(12 * 60, math.max);
      var end = y;
      for (final (n, d) in days.indexed) {
        final x = n * (box + gap), bar = high * int.parse(d[1]) / most;
        if (bar > 0) {
          canvas.drawRRect(RRect.fromRectAndCorners(Rect.fromLTWH(x, y + high - bar, box, bar),
            topLeft: const Radius.circular(5), topRight: const Radius.circular(5)), ink);
        }
        canvas.drawRect(Rect.fromLTWH(x, y + high - 2, box, 2), ink);
        var down = y + high + 3;
        double cell(String value, {bool bold = false}) => put(write(value, box, size: 16, bold: bold, align: TextAlign.center, fit: true), x, down);
        down += cell(d[0]);
        if (d.length == 2) down += cell('–', bold: true);
        for (final (k, span) in d.skip(2).indexed) {
          final hours = span.split('–');
          if (k > 0) down += 5;
          down += cell(hours.first, bold: true);
          down += cell(hours.last);
        }
        end = math.max(end, down);
      }
      y = end + 6;
    } else if (raw.contains('\t')) {
      final cells = raw.split('\t');
      final [a, b] = [for (final c in cells.take(2)) (c.startsWith('*') ? c.substring(1) : c, c.startsWith('*'))];
      final right = math.min(wide(b.$1, 21, bold: b.$2) + 2, w * .7);
      final l = write(a.$1, w - right - 10, bold: a.$2),
          r = write(b.$1, right, bold: b.$2, align: TextAlign.right, fit: true);
      final h = math.max(l.height, r.height);
      put(l, 0, y);
      put(r, w - right, y);
      y += h + 5;
    } else if (raw.startsWith('^')) {
      // The end of the slip: thanks, the restaurant and when it was printed.
      y += 14;
      y += put(write('Emeğinize sağlık!', w, size: 27, heading: true, align: TextAlign.center), 0, y);
      y += put(write('Nohut Falafel', w, align: TextAlign.center), 0, y);
      y += put(write('${raw.substring(1)} · MALİ FİŞ DEĞİLDİR', w, size: 16, align: TextAlign.center, fit: true), 0, y);
    } else {
      y += put(write(raw, w, size: 18), 0, y) + 6;
    }
    if (y > 15000) throw const FormatException('Fiş çok uzun; daha kısa bir dönem seçin');
  }
  return y;
}
