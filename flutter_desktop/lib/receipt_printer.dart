import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import 'operations.dart';
import 'pos_logic.dart';
import 'pos_store.dart';
import 'receipt_language.dart';
import 'receipt_layout.dart';
import 'trendyol_go_readonly.dart';
import 'test_build.dart';

typedef PrintTransport = Future<void> Function(String text, String printer);

/// One laptop owns the queue. A spool acknowledgement is not a paper sensor.
class ReceiptPrinter {
  ReceiptPrinter(this.store, {PrintTransport? transport})
    : transport =
          transport ??
          ((text, printer) => windowsPrint(
            text,
            printer,
            settings: store.read().data['settings'] as Map?,
          ));
  final PosStore store;
  final PrintTransport transport;
  bool _busy = false, _disposed = false;
  bool get busy => _busy;
  Timer? _timer;

  void start() {
    // A crash during spooling is ambiguous: never blindly print it twice.
    final snap = store.read(), next = copyJson(store.read().data);
    var changed = false;
    for (final j in (next['printJobs'] as List).cast<Map>()) {
      if (j['state'] == 'Gönderiliyor') {
        j['state'] = 'Kontrol gerekli';
        j['error'] =
            'Program gönderim sırasında kapandı; yazıcıyı kontrol edin.';
        changed = true;
      }
    }
    for (final order in mutableTgoOrders(next)) {
      if (order['kitchenPrintState'] == 'Gönderiliyor') {
        order['kitchenPrintState'] = 'Kontrol gerekli';
        changed = true;
      }
    }
    if (changed) store.replace(next, snap.revision);
    _timer = Timer.periodic(
      const Duration(milliseconds: 800),
      (_) => unawaited(pump()),
    );
  }

  Future<void> pump() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final snap = store.read(), next = copyJson(snap.data);
      final settings = next['settings'] as Map? ?? {};
      final printer = '${settings['printerName'] ?? ''}'.trim();
      if (printer.isEmpty) return;
      final paymentOnly = settings['receiptPolicy'] == 'onPayment';
      // Trendyol kitchen tickets follow the same rules as Masa / Gel-Al:
      // one printer, printed only while automatic kitchen tickets are on,
      // and never for tickets queued before automatic printing was enabled.
      // Trendyol tickets are queued by the owner's Kabul Et click itself.
      final kitchenOn = !paymentOnly;
      for (final order in mutableTgoOrders(next)) {
        if (order['kitchenPrintState'] != 'Bekliyor') continue;
        final manual = order['kitchenManualAt'] is String;
        if (!kitchenOn && !manual) continue;
        final queuedAt = '${order['kitchenQueuedAt'] ?? ''}';
        if (!manual && settings['autoPrintEnabledAt'] != null &&
            queuedAt.compareTo('${settings['autoPrintEnabledAt']}') < 0) {
          continue;
        }
        if (!tgoKitchenActive(order)) {
          order['kitchenPrintState'] = 'Atlandı';
          store.replace(next, snap.revision);
          return;
        }
        order['kitchenPrintState'] = 'Gönderiliyor';
        order.remove('kitchenManualAt');
        if (!store.replace(next, snap.revision).ok) return;
        var outcome = 'Kuyruğa gönderildi';
        String? reason;
        try {
          await transport(tgoKitchenTicket(order), printer);
        } catch (e) {
          // Keep the printer's reason: "Kontrol gerekli" alone told the
          // owner nothing about why the Trendyol fiş did not come out.
          outcome = 'Kontrol gerekli';
          reason = '$e'.replaceFirst('FormatException: ', '');
        }
        if (_disposed) return;
        final key = tgoOrderKey(order);
        _commitAfterPrint((updated) {
          for (final target in mutableTgoOrders(updated)) {
            if (tgoOrderKey(target) == key &&
                target['kitchenPrintState'] == 'Gönderiliyor') {
              target['kitchenPrintState'] = outcome;
              if (reason == null) {
                target.remove('kitchenPrintError');
              } else {
                target['kitchenPrintError'] = reason.length > 300 ? reason.substring(0, 300) : reason;
              }
            }
          }
        });
        return;
      }
      // Only a deliberate request prints: a Hesap Özeti (paymentReceipt) or an
      // order slip someone released with Fiş Yazdır (`manualAt`). No job ever
      // prints just because it was created, edited, paid, synced or replayed.
      Map? job;
      for (final candidate in (next['printJobs'] as List).cast<Map>()) {
        final o = mutableOrder(next, candidate['orderId'] as int);
        if ((candidate['kind'] == 'paymentReceipt' || candidate['manualAt'] is String) &&
            candidate['state'] == 'Bekliyor' &&
            candidate['createdAt'] is String &&
            o != null &&
            (o['cancelled'] != true || correctionKitchenJob(next, candidate)) &&
            !isPlatform(o)) {
          job = candidate;
          break;
        }
      }
      if (job == null) return;
      final id = job['orderId'], batch = job['batchId'];
      final text = job['kind'] == 'paymentReceipt'
          ? receiptInLanguage(job['text'] as String, ReceiptLanguage.of(job['language']), next)
          : receiptText(next, Map<String, dynamic>.from(job));
      job['state'] = 'Gönderiliyor';
      job['attempts'] = (job['attempts'] as int? ?? 0) + 1;
      if (!store.replace(next, snap.revision).ok) return;
      String? failure;
      try {
        await transport(text, printer);
      } catch (e) {
        failure = '$e';
      }
      if (_disposed) return;
      // Read current state after I/O, preserving intervening phone orders.
      final spooledAt = DateTime.now().toUtc().toIso8601String();
      _commitAfterPrint((finished) {
        for (final target in (finished['printJobs'] as List).cast<Map>()) {
          if (target['orderId'] != id || target['batchId'] != batch ||
              target['state'] != 'Gönderiliyor') {
            continue;
          }
          target['state'] = failure == null
              ? 'Kuyruğa gönderildi'
              : 'Kontrol gerekli';
          target['error'] = failure ?? '';
          target['spooledAt'] = spooledAt;
        }
      });
    } finally {
      _busy = false;
    }
  }

  /// Records a print outcome after the printer I/O. A phone or POS write
  /// in the meantime changes the revision, so re-read and retry; otherwise
  /// the job would stay 'Gönderiliyor' (and block deleting its order) until
  /// the next restart. (Gemini QA-13)
  @visibleForTesting
  bool commitAfterPrint(void Function(Json) apply, {int attempts = 5}) =>
      _commitAfterPrint(apply, attempts: attempts);

  bool _commitAfterPrint(void Function(Json) apply, {int attempts = 5}) {
    for (var i = 0; i < attempts; i++) {
      final current = store.read(), next = copyJson(current.data);
      apply(next);
      if (store.replace(next, current.revision).ok) return true;
    }
    return false;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}

/// Prints [text]. When the Windows driver reports (before printing anything)
/// that it prints shorter pages than the fiş, the fiş is split into parts that
/// fit and sent again once. Nothing has come out of the printer at that point.
Future<void> windowsPrint(String text, String printer, {Map? settings}) async {
  try {
    await _windowsPrintOnce(text, printer, settings: settings);
  } on FormatException catch (e) {
    final limit = driverPartLimitMm(e.message);
    if (limit == null) rethrow;
    if (limit < ReceiptSplit.minMm) {
      throw FormatException(
        'Yazıcı sürücüsü en fazla $limit mm uzunlukta sayfa basıyor. '
        'Ayarlar › Yazıcı › Yazdırma yöntemi: ESC/POS seçin.',
      );
    }
    final current = (settings?['receiptMaxPartMm'] as num?)?.toDouble() ?? ReceiptSplit.defaultMaxPartMm;
    final retry = {...?settings, 'receiptSplitLong': true,
      'receiptMaxPartMm': math.min(current, limit.toDouble()).floorToDouble()};
    try {
      await _windowsPrintOnce(text, printer, settings: retry);
    } on FormatException catch (again) {
      if (driverPartLimitMm(again.message) == null) rethrow;
      throw const FormatException('Fiş yazıcı sürücüsünün sayfa boyuna sığmadı. '
          'Ayarlar › Yazıcı › Uzun fişi böl: parça uzunluğunu düşürün ya da ESC/POS seçin.');
    }
  }
}

/// The page length the driver accepts, from the preflight marker, or null.
@visibleForTesting
int? driverPartLimitMm(String message) {
  final m = RegExp(r'NOHUT_MAX_PART_MM=(-?\d+)').firstMatch(message);
  return m == null ? null : int.tryParse(m.group(1)!);
}

Future<void> _windowsPrintOnce(String text, String printer, {Map? settings}) async {
  if (nohutTestBuild) throw const TestBuildBlocked('yazdırma');
  if (!Platform.isWindows) {
    throw const FormatException('Windows yazıcısı gerekir');
  }
  final dir = await Directory.systemTemp.createTemp('nohut-receipt-');
  try {
    final cfg = ReceiptDimensions(settings);
    final transport = settings?['receiptTransport'] ?? 'windows';
    if (!['windows', 'escpos'].contains(transport))
      throw const FormatException('Yazdırma yöntemi geçersiz');
    if (transport == 'escpos' && cfg.offset != 0)
      throw const FormatException(
        'ESC/POS için yatay kaydırma 0 olmalı; kağıdı ortalayın',
      );
    final artwork = await renderReceipt(text, settings: settings);
    // A very long slip goes out as consecutive parts (Ayarlar › Yazıcı ›
    // Uzun fişi böl), because receipt drivers reject over-long pages.
    final parts = await splitReceipt(
      artwork,
      settings: settings,
    );
    final images = <String>[], raws = <String>[];
    for (var i = 0; i < parts.length; i++) {
      images.add('${dir.path}/receipt-${i + 1}.png');
      await File(images.last).writeAsBytes(parts[i].png);
      raws.add('${dir.path}/receipt-${i + 1}.bin');
      if (transport == 'escpos')
        await File(raws.last).writeAsBytes(escPosReceipt(parts[i]));
    }
    await File('${dir.path}/job.json').writeAsString(
      jsonEncode({
        'printer': printer,
        'transport': transport,
        'imagePaths': images,
        'rawPaths': raws,
        'paperWidthMm': cfg.paper,
        'printableWidthMm': cfg.width,
        'marginMm': cfg.margin,
        'offsetMm': cfg.offset,
      }),
    );
    final executable =
        '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
    final script = await rootBundle.loadString(
      'assets/printing/print-raster.ps1',
    );
    final body = script.replaceFirst(
      RegExp(r'^param[^\n]*\n'),
      r'$JobPath = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($env:NOHUT_RECEIPT_JOB))'
      '\n',
    );
    final command =
        '[Console]::OutputEncoding = [Text.UTF8Encoding]::new(\$false)\n'
        'try {\n$body\n'
        r'} catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }'
        '\nexit 0';
    // PowerShell's EncodedCommand expects UTF-16LE; job data never enters source.
    final encoded = base64Encode([
      for (final unit in command.codeUnits) ...[unit & 255, unit >> 8],
    ]);
    final process = await Process.start(
      executable,
      ['-NoProfile', '-NonInteractive', '-EncodedCommand', encoded],
      environment: {
        'NOHUT_RECEIPT_JOB': base64Encode(utf8.encode('${dir.path}/job.json')),
      },
    );
    await process.stdin.close();
    final output = process.stdout.drain<void>();
    final errors = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    int code;
    try {
      code = await process.exitCode.timeout(const Duration(seconds: 45));
    } on TimeoutException {
      process.kill();
      await process.exitCode;
      throw const FormatException(
        'Yazıcı yanıtı belirsiz. Tekrar basmadan önce çıktıyı kontrol edin.',
      );
    }
    await output;
    final error = await errors;
    if (code != 0) throw FormatException('Yazıcı hatası: $error');
  } finally {
    await dir.delete(recursive: true);
  }
}
