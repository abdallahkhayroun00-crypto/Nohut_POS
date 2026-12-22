import 'dart:convert';

import 'package:flutter/material.dart';

import 'brand.dart';
import 'ledger_ui.dart';
import 'operations.dart';
import 'pos_logic.dart';
import 'receipt_layout.dart';

/// The same artwork is submitted to the physical printer.
class ReceiptPreview extends StatefulWidget {
  const ReceiptPreview({super.key, this.order, this.text, this.settings})
    : assert(order != null || text != null);
  final Json? order;

  /// Any slip text (Sipariş Fişi, Trendyol, Toplu Hesap); defaults to the
  /// order's Hesap Özeti.
  final String? text;
  final Map? settings;
  String get slip => text ?? billText(order!);
  @override
  State<ReceiptPreview> createState() => _ReceiptPreviewState();
}

class _ReceiptPreviewState extends State<ReceiptPreview> {
  late Future<ReceiptArtwork> artwork;
  late String signature;
  String? configurationError;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    signature = jsonEncode([widget.order, widget.text, widget.settings]);
    try {
      ReceiptDimensions(widget.settings);
      configurationError = null;
      artwork = renderReceipt(widget.slip, settings: widget.settings);
    } on FormatException catch (e) {
      configurationError = e.message;
    }
  }

  @override
  void didUpdateWidget(covariant ReceiptPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (signature != jsonEncode([widget.order, widget.text, widget.settings])) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (configurationError != null)
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text('Ayarlar → Yazıcı: $configurationError'),
      );
    final cfg = ReceiptDimensions(widget.settings);
    final left = (cfg.paper - cfg.width) / 2 + cfg.offset;
    return Semantics(
      label: '${receiptTitle(widget.slip)}\n${widget.slip}\nAfiyet olsun!',
      image: true,
      child: Container(
        width: cfg.paper * 5,
        color: Colors.white,
        padding: EdgeInsets.only(
          left: left * 5,
          right: (cfg.paper - cfg.width - left) * 5,
        ),
        child: FutureBuilder<ReceiptArtwork>(
          future: artwork,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return Padding(
                padding: const EdgeInsets.all(12),
                child: Text('Fiş hazırlanamadı: ${snapshot.error}'),
              );
            if (!snapshot.hasData)
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Fiş hazırlanıyor…', textAlign: TextAlign.center),
              );
            return Image.memory(
              snapshot.data!.png,
              key: const ValueKey('receipt-artwork'),
              width: cfg.width * 5,
              fit: BoxFit.fitWidth,
              excludeFromSemantics: true,
            );
          },
        ),
      ),
    );
  }
}

/// Ayarlar › Yazıcı & Fiş: the paper as it leaves the printer, in millimetres.
/// Same artwork and same cuts as the real print, with a ruler, the edges of
/// the print width and, on a long slip, every part and its blank start.
class ReceiptPaper extends StatefulWidget {
  const ReceiptPaper({super.key, required this.text, required this.settings});
  final String text;
  final Map settings;
  @override
  State<ReceiptPaper> createState() => _ReceiptPaperState();
}

class _ReceiptPaperState extends State<ReceiptPaper> {
  /// Screen pixels per millimetre.
  static const _scale = 5.0;
  Future<List<ReceiptArtwork>>? _parts;
  String _signature = '';

  void _load() {
    final signature = jsonEncode([widget.text, widget.settings]);
    if (signature == _signature) return;
    _signature = signature;
    final settings = {...widget.settings}, text = widget.text;
    _parts = renderReceipt(text, settings: settings).then((art) => splitReceipt(art, settings: settings));
  }

  static String _mm(int dots) => '${(dots / 8).round()} mm';

  Widget _part(ReceiptArtwork art, ReceiptDimensions cfg, double lead) {
    final left = (cfg.paper - cfg.width) / 2 + cfg.offset, height = art.height / 8 * _scale;
    return Container(
      width: cfg.paper * _scale, height: height,
      decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Color(0x26123B2D), blurRadius: 8, offset: Offset(0, 2))]),
      child: Stack(children: [
        // The old picture stays until the new one is ready: no flicker.
        Positioned(left: left * _scale, top: 0, width: cfg.width * _scale, height: height,
          child: Image.memory(art.png, fit: BoxFit.fill, gaplessPlayback: true, excludeFromSemantics: true)),
        if (lead > 0) Positioned(left: 0, right: 0, top: 0, height: lead * _scale, child: Container(
          key: const ValueKey('receipt-lead'), color: NohutBrand.warningSoft, alignment: Alignment.center,
          child: Text('Boş başlangıç · ${lead.round()} mm', style: Ledger.small.copyWith(color: NohutBrand.warning)))),
        for (final x in [left, left + cfg.width]) Positioned(left: x * _scale - .5, top: 0, bottom: 0, width: 1,
          child: const CustomPaint(painter: _Dashes())),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ReceiptDimensions cfg;
    final ReceiptSplit split;
    try {
      cfg = ReceiptDimensions(widget.settings);
      split = ReceiptSplit(widget.settings);
    } on FormatException catch (e) {
      return Padding(padding: const EdgeInsets.all(16), child: Text(e.message, style: Ledger.small.copyWith(color: NohutBrand.danger)));
    }
    _load();
    return Semantics(label: '${receiptTitle(widget.text)}\n${widget.text}', image: true, child: FutureBuilder<List<ReceiptArtwork>>(
      future: _parts,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Padding(padding: const EdgeInsets.all(16), child: Text('Fiş hazırlanamadı: ${snapshot.error}'));
        final parts = snapshot.data;
        if (parts == null) return const Padding(padding: EdgeInsets.all(24), child: Text('Fiş hazırlanıyor…', textAlign: TextAlign.center));
        return FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.topCenter, child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: cfg.paper * _scale, height: 22, child: CustomPaint(painter: _Ruler(cfg.paper, _scale))),
          for (final (i, art) in parts.indexed) ...[
            _part(art, cfg, parts.length > 1 && i == 0 ? split.topLeadMm : 0),
            Padding(padding: const EdgeInsets.only(top: 6, bottom: 14), child: Text(
              parts.length == 1 ? 'Uzunluk ${_mm(art.height)}' : '${i + 1}. parça · ${_mm(art.height)}', style: Ledger.small)),
          ],
        ]));
      }));
  }
}

class _Dashes extends CustomPainter {
  const _Dashes();
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = NohutBrand.gold;
    for (var y = 0.0; y < size.height; y += 8) {
      canvas.drawRect(Rect.fromLTWH(0, y, 1, 4), paint);
    }
  }
  @override
  bool shouldRepaint(_Dashes old) => false;
}

/// Millimetres across the paper: a tick every 5, a number every 10.
class _Ruler extends CustomPainter {
  const _Ruler(this.mm, this.scale);
  final double mm, scale;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = NohutBrand.muted;
    for (var v = 0; v <= mm; v += 5) {
      final long = v % 10 == 0;
      canvas.drawRect(Rect.fromLTWH(v * scale - (v == 0 ? 0 : .5), size.height - (long ? 7 : 4), 1, long ? 7 : 4), paint);
      if (!long || v == 0) continue;
      final text = TextPainter(text: TextSpan(text: '$v', style: const TextStyle(fontFamily: NohutBrand.bodyFont, fontSize: 10, color: NohutBrand.muted)),
        textDirection: TextDirection.ltr)..layout();
      text.paint(canvas, Offset(v * scale - text.width / 2, 0));
    }
  }
  @override
  bool shouldRepaint(_Ruler old) => old.mm != mm || old.scale != scale;
}
