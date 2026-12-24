import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/brand.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/receipt_layout.dart';
import 'package:nohut_falafel_desktop/trendyol_go_readonly.dart';

/// White artwork with black "text lines" of [lineDots] rows every [pitch].
ReceiptArtwork striped(int height, {int pitch = 30, int lineDots = 22}) {
  const width = 16;
  final rgba = Uint8List(width * height * 4)..fillRange(0, width * height * 4, 255);
  for (var y = 0; y < height; y++) {
    if (y % pitch < lineDots) {
      for (var x = 0; x < width; x++) {
        final i = (y * width + x) * 4;
        rgba[i] = rgba[i + 1] = rgba[i + 2] = 0;
      }
    }
  }
  return ReceiptArtwork(Uint8List(0), rgba, width, height);
}

bool inkRow(ReceiptArtwork art, int y) => art.rgba[(y * art.width) * 4] == 0;

Json bigOrder(int items) => {
      'dailyNumber': 42,
      ...normalizeTgoPackage({
        'id': 'pkg-big',
        'orderNumber': '987654',
        'orderCode': 'AB12C',
        'packageStatus': 'Picking',
        'deliveryType': 'GO',
        'packageCreationDate': 1763503200000,
        'totalPrice': 4380.0,
        'lines': [
          for (var i = 0; i < items; i++)
            {
              'name': 'Falafel Dürüm Menü ${i + 1}',
              'price': 365.0,
              'items': [{'isCancelled': false}],
              'removedIngredients': [{'name': 'Domates'}],
              'modifierProducts': [{'name': 'Patates (Büyük)'}],
            },
        ],
      }),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('settings: on by default at 200 mm, can be turned off, bad length refused', () {
    expect(ReceiptSplit(null).enabled, true);
    expect(ReceiptSplit(null).maxPartMm, 200);
    expect(ReceiptSplit({'receiptSplitLong': false}).enabled, false);
    expect(() => ReceiptSplit({'receiptMaxPartMm': 20}), throwsFormatException);
    expect(() => ReceiptSplit({'receiptMaxPartMm': double.nan}), throwsFormatException);
  });

  test('cuts cover every row once, keep each part under the limit and never slice a line', () {
    final art = striped(5000);
    const maxDots = 1600, gap = 32;
    final cuts = receiptCuts(art, maxDots, gap);
    expect(cuts.length, greaterThanOrEqualTo(4));
    expect(cuts.first.$1, 0);
    expect(cuts.last.$2, 5000);
    for (var i = 0; i < cuts.length; i++) {
      final (top, bottom) = cuts[i];
      if (i > 0) expect(top, cuts[i - 1].$2, reason: 'no gap, no overlap');
      final edges = (i == 0 ? 0 : gap) + (i == cuts.length - 1 ? 0 : gap);
      expect(bottom - top + edges, lessThanOrEqualTo(maxDots));
      if (i < cuts.length - 1) {
        expect(inkRow(art, bottom - 1) && inkRow(art, bottom), false,
            reason: 'cut $i falls on a blank row, not through a text line');
        expect(inkRow(art, bottom), false);
      }
    }
  });

  test('a short slip stays one piece; disabled split keeps a long slip whole', () async {
    final short = striped(800);
    expect(receiptCuts(short, 1600, 32), [(0, 800)]);
    final long = striped(4000);
    final whole = await splitReceipt(long, settings: {'receiptSplitLong': false});
    expect(whole, hasLength(1));
    expect(identical(whole.single, long), true);
  });

  test('blank start of a split slip: on Windows only, bad length refused', () {
    expect(ReceiptSplit(null).topLeadMm, 14);
    expect(ReceiptSplit({'receiptTopLeadMm': 0}).topLeadDots, 0);
    expect(ReceiptSplit({'receiptTransport': 'escpos'}).topLeadDots, 0);
    expect(() => ReceiptSplit({'receiptTopLeadMm': 31}), throwsFormatException);
    // A slip that fits by itself but not with the lead still has every row once.
    for (final height in [1600, 1601, 1650, 1700, 2900, 5000]) {
      final cuts = receiptCuts(striped(height), 1600, 32, leadDots: 112);
      expect(cuts.length == 1, height <= 1600);
      expect(cuts.first.$1, 0);
      expect(cuts.last.$2, height);
      for (var i = 0; i < cuts.length; i++) {
        if (i > 0) expect(cuts[i].$1, cuts[i - 1].$2);
        final edges = cuts.length == 1 ? 0 : (i == 0 ? 112 : 40) + (i == cuts.length - 1 ? 0 : 32);
        expect(cuts[i].$2 - cuts[i].$1 + edges, lessThanOrEqualTo(1600));
      }
    }
  });

  test('a slip is cut at the widest blank strip, not between two lines of one product', () {
    // Lines every 30 rows (8 blank); one section break of 40 blank rows.
    final art = striped(2400);
    for (var y = 1020; y < 1052; y++) {
      for (var i = y * 16 * 4; i < (y + 1) * 16 * 4; i++) {
        art.rgba[i] = 255;
      }
    }
    final cuts = receiptCuts(art, 1600, 32, leadDots: 112);
    expect(cuts, hasLength(2));
    expect(cuts.first.$2, inInclusiveRange(1012, 1052));
    // A solid block (the review card with its QR) is not sliced: 500 rows of
    // text, then 800 solid rows that do not fit under them.
    final card = striped(1400);
    for (var i = 500 * 16 * 4; i < 1300 * 16 * 4; i++) {
      card.rgba[i] = i % 4 == 3 ? 255 : 0;
    }
    final parts = receiptCuts(card, 1100, 32, leadDots: 112);
    expect(parts, hasLength(2));
    expect(parts.first.$2, lessThanOrEqualTo(500));
    // Not at the price of a third part: 2800 rows need the longer first part.
    expect(receiptCuts(striped(2800), 1600, 32, leadDots: 112), hasLength(2));
  });

  testWidgets('long priced Trendyol GO ticket prints as 2+ parts; short one is untouched', (t) async {
    await t.runAsync(() async {
      final body = FontLoader(NohutBrand.bodyFont)
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Regular.ttf'))
        ..addFont(rootBundle.load('assets/brand/fonts/Barlow-Bold.ttf'));
      final heading = FontLoader(NohutBrand.headingFont)
        ..addFont(rootBundle.load('assets/brand/fonts/BreeSerif-Regular.ttf'));
      await Future.wait([body.load(), heading.load()]);
    });
    const settings = {'paperWidthMm': 57, 'printableWidthMm': 48};
    final small = (await t.runAsync(() async {
      final art = await renderReceipt(tgoKitchenTicket(bigOrder(2)), settings: settings);
      return (art, await splitReceipt(art, settings: settings));
    }))!;
    expect(small.$2, hasLength(1));
    expect(identical(small.$2.single, small.$1), true,
        reason: 'normal tickets keep the approved layout byte for byte');

    final big = (await t.runAsync(() async {
      final art = await renderReceipt(tgoKitchenTicket(bigOrder(12)), settings: settings);
      return (art, await splitReceipt(art, settings: settings));
    }))!;
    final (art, parts) = big;
    expect(art.height, greaterThan(200 * 8));
    expect(parts.length, greaterThanOrEqualTo(2));
    // 14 mm of paper before the slip starts, then the same rows as before.
    const lead = 14 * 8;
    expect(parts.first.rgba.sublist(lead * art.width * 4, (lead + 400) * art.width * 4),
        art.rgba.sublist(0, 400 * art.width * 4));
    // Every following part starts with the feed mark and 5 mm of blank paper,
    // so the slip has no 2 cm hole between two sections (owner photo, 24 Dec).
    const next = 5 * 8;
    for (final (i, p) in parts.indexed) {
      final blank = i == 0 ? lead : next;
      final mark = p.rgba.sublist(0, 2 * p.width * 4), top = p.rgba.sublist(2 * p.width * 4, blank * p.width * 4);
      expect(mark.contains(0), true, reason: 'the mark that makes the driver feed the blank rows');
      expect(top.every((v) => v == 255), true, reason: 'no text where the printer loses rows');
      if (i > 0) {
        final row = List.generate(p.height, (y) => y).skip(2).firstWhere((y) =>
            p.rgba.sublist(y * p.width * 4, (y + 1) * p.width * 4).any((v) => v < 170));
        expect(row, lessThanOrEqualTo(next + 4 * 8), reason: 'part $i starts right after its blank rows');
      }
      expect(p.width, art.width);
      expect(p.height, lessThanOrEqualTo(200 * 8));
      expect(p.rgba.length, p.width * p.height * 4);
      expect(escPosReceipt(p), isNotEmpty, reason: 'ESC/POS accepts each part');
    }
    final out = Platform.environment['NOHUT_RENDER_DIR'];
    if (out != null) {
      File('$out/tgo-long-whole.png')..createSync(recursive: true)..writeAsBytesSync(art.png);
      for (var i = 0; i < parts.length; i++) {
        File('$out/tgo-long-part-${i + 1}.png').writeAsBytesSync(parts[i].png);
      }
      File('$out/tgo-short.png').writeAsBytesSync(small.$1.png);
    }
  });

  group('kitchen ticket is queued once when the order is first seen accepted', () {
    final now = DateTime.utc(2026, 12, 17, 12, 0);
    Json order(String status, {Duration age = const Duration(minutes: 3)}) => {
          'status': status,
          'createdAt': now.subtract(age).toIso8601String(),
        };

    test('Kabul Et on POS / phone (Created → Picking) and fast Hazır (Created → Invoiced)', () {
      expect(tgoAcceptedSinceLastSync(order('Created'), order('Picking'), now), true);
      expect(tgoAcceptedSinceLastSync(order('Created'), order('Invoiced'), now), true);
    });

    test('accepted on the Trendyol panel or auto-accepted between two syncs (never seen as Created)', () {
      expect(tgoAcceptedSinceLastSync(null, order('Picking'), now), true);
      expect(tgoAcceptedSinceLastSync(null, order('Invoiced'), now), true);
    });

    test('not for still-waiting, already-known, cancelled, test or old backlog orders', () {
      expect(tgoAcceptedSinceLastSync(null, order('Created'), now), false);
      expect(tgoAcceptedSinceLastSync(order('Picking'), order('Picking'), now), false);
      expect(tgoAcceptedSinceLastSync(order('Created'), order('Cancelled'), now), false);
      expect(tgoAcceptedSinceLastSync(null, {...order('Picking'), 'testPackage': true}, now), false);
      expect(tgoAcceptedSinceLastSync(null, order('Picking', age: const Duration(hours: 2)), now), false,
          reason: 'restart after a long outage must not print a backlog');
      expect(tgoAcceptedSinceLastSync(null, order('Picking', age: const Duration(days: 1)), now), false);
    });
  });
}
