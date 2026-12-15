import 'dart:convert';
import 'package:flutter/material.dart';
import 'operations_ui.dart' show askFields;
import 'pos_logic.dart';
import 'order_reporting.dart';

bool protectedSale(Json db, int id) =>
    asMaps(db['terminalAttempts']).any((r) => r['orderId'] == id) ||
    asMaps(db['printJobs']).any((r) => r['orderId'] == id && r['state'] == 'Gönderiliyor');

bool canCorrectSale(Json order) {
  final payments = asMaps(order['payments']);
  final batches = asMaps(order['batches']);
  if (!['Masa','Gel-Al'].contains(order['source']) ||
      order['closed'] != true || order['cancelled'] == true ||
      order['terminalPending'] != null || asMaps(order['guestChecks']).isNotEmpty ||
      batches.length != 1 || payments.length != 1 ||
      orderTotalCents(order) != orderPaidCents(order) ||
      activeLines(order).length != asMaps(batches.single['lines']).length) return false;
  final p = payments.single;
  return ['Nakit','Kart'].contains(p['method']) &&
      p.keys.every(const {'createdAt','method','amount','received','change','time','by'}.contains);
}

// Reconcile an already collected sale. No queue, gateway or payment command.
void recordHistory(Json db, {Json? original, required String day,
    required String time, required int table, required String method,
    required List<Json> lines, required String reason, DateTime? now}) {
  final clock = (now ?? DateTime.now()).toUtc();
  if (!validBusinessDate(day) || day.compareTo(istanbulDay(clock)) >= 0 ||
      !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time) ||
      table < 0 || table > 5 || !['Nakit','Kart'].contains(method) ||
      reason.trim().isEmpty || reason.length > 250 ||
      lines.any((l) => '${l['name'] ?? ''}'.trim().isEmpty)) {
    throw const FormatException('Geçmiş bir gün, geçerli saat, ürün ve neden girin.');
  }
  validateProductLines(lines);
  final total = lines.fold<int>(0,(n,l) => n + cents(l['price']) * (l['qty'] as int));
  if (total <= 0 || total > 100000000) throw const FormatException('Toplam tutar geçersiz.');
  final rows = db['orders'] as List;
  final index = original == null ? -1 : rows.indexWhere((o) => o['id'] == original['id']);
  if (original != null && (index < 0 || jsonEncode(rows[index]) != jsonEncode(original) ||
      protectedSale(db, original['id'] as int) ||
      !canCorrectSale(original) || (original['table'] ?? 0) != table ||
      istanbulDay(DateTime.parse(original['createdAt'] as String)) != day)) {
    throw const FormatException('Kayıt değişti veya korumalı. Yeniden açın.');
  }
  final stamp = DateTime.parse('${day}T$time:00+03:00').toUtc().toIso8601String();
  final order = original == null ? <String,dynamic>{
    'id': db['nextId'], 'source': table == 0 ? 'Gel-Al' : 'Masa',
    'table': table == 0 ? null : table, 'createdAt': stamp, 'created': time,
    'closed': true, 'closedAt': stamp, 'tableReleased': true,
    'serviceStatus': 'Teslim Edildi', if (table == 0) 'deliveredAt': stamp,
    'events': <dynamic>[], 'batches': [<String,dynamic>{
      'id': 1, 'createdAt': stamp, 'time': time, 'staff': 'Kasa (PC)',
    }],
  } : copyJson(original);
  final prior = asMaps(order['payments']).firstOrNull;
  final batch = (order['batches'] as List).single as Map;
  String summary(List<Json> items) => items.map((l) =>
      "${l['qty']}× ${l['name']} @ ${formatTry(cents(l['price']))}").join(', ');
  final before = original == null ? 'Yeni' :
      "${summary(activeLines(original))} · ${prior?['method']} ${formatTry(orderTotalCents(original))}";
  batch['lines'] = lines;
  if (prior == null || prior['method'] != method || cents(prior['amount']) != total) {
    order['payments'] = [<String,dynamic>{
      'createdAt': prior?['createdAt'] ?? stamp, 'time': prior?['time'] ?? time,
      'method': method, 'by': prior?['by'] ?? 'Kasa (PC)', 'amount': fromCents(total),
      'received': method == 'Nakit' ? fromCents(total) : null,
      'change': method == 'Nakit' ? 0 : null,
    }];
  }
  (order.putIfAbsent('events', () => <dynamic>[]) as List).add(
    '${clock.toIso8601String()} · Kasa (PC) · Geçmiş kayıt · $reason · $before → ${summary(lines)} · $method ${formatTry(total)}');
  if (original == null) {
    db['nextId'] = (db['nextId'] as int) + 1;
    rows.add(order);
    assignDailyNumbers(db);
  } else {
    rows[index] = order;
  }
}

Future<String?> historyDialog(BuildContext context,
    bool Function(void Function(Json)) edit, {Json? original, required String initialDay}) async {
  final yesterday = DateTime.parse(istanbulDay(DateTime.now())).subtract(const Duration(days: 1));
  var date = original == null ? DateTime.tryParse(initialDay) ?? yesterday :
      DateTime.parse(istanbulDay(DateTime.parse(original['createdAt'] as String)));
  if (date.isAfter(yesterday)) date = yesterday;
  var time = const TimeOfDay(hour: 12, minute: 0);
  var table = (original?['table'] as int?) ?? 0;
  var method = original == null ? 'Nakit' : asMaps(original['payments']).single['method'] as String;
  final lines = original == null ? <Json>[] : activeLines(original);
  var reason = '';
  return showDialog<String>(context: context, barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
      final day = date.toIso8601String().substring(0,10);
      final hour = '${time.hour.toString().padLeft(2,'0')}:${time.minute.toString().padLeft(2,'0')}';
      final total = lines.fold<int>(0,(n,l) => n + cents(l['price']) * (l['qty'] as int));
      Future<void> item([int? i]) async {
        final row = i == null ? <String,dynamic>{} : lines[i];
        final answer = await askFields(ctx,'Ürün bilgileri',[
          ('Ürün adı','${row['name'] ?? ''}'), ('Adet','${row['qty'] ?? 1}'),
          ('Birim fiyat (₺)','${row['price'] ?? ''}'),
        ], validate: (v) {
          final q = int.tryParse(v[1]) ?? 0;
          return v[0].trim().isEmpty || q < 1 || q > 1000 ||
              !RegExp(r'^\d{1,7}([.,]\d{1,2})?$').hasMatch(v[2])
              ? 'Ad, adet ve birim fiyatı kontrol edin' : null;
        });
        if (answer == null || !ctx.mounted) return;
        refresh(() {
          if (i == null) lines.add(row);
          row['name'] = answer[0].trim();
          row['qty'] = int.parse(answer[1]);
          row['price'] = double.parse(answer[2].replaceAll(',','.'));
        });
      }
      return AlertDialog(
        title: Text(original == null ? 'Geçmiş Sipariş Ekle' : 'Siparişi Düzelt · $day'),
        content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Yalnızca daha önce tahsil edilen satışlar. Raporlar değişir. Fiş basılmaz, bankaya işlem gönderilmez.'),
            if (original == null) Wrap(spacing: 10, children: [
              TextButton.icon(icon: const Icon(Icons.calendar_month), label: Text(day),
                onPressed: () async {
                  final d = await showDatePicker(context: ctx, initialDate: date,
                    firstDate: DateTime(1), lastDate: yesterday);
                  if (d != null && ctx.mounted) refresh(() => date = d);
                }),
              TextButton.icon(icon: const Icon(Icons.schedule), label: Text(hour),
                onPressed: () async {
                  final t = await showTimePicker(context: ctx, initialTime: time);
                  if (t != null && ctx.mounted) refresh(() => time = t);
                }),
              DropdownButton<int>(value: table, items: [
                for (var t = 0; t <= 5; t++)
                  DropdownMenuItem(value: t, child: Text(t == 0 ? 'Gel-Al' : 'Masa $t')),
              ], onChanged: (t) => refresh(() => table = t!)),
            ]),
            for (var i = 0; i < lines.length; i++) ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text("${lines[i]['qty']} × ${lines[i]['name']}"),
              subtitle: Text('Birim fiyat · ${formatTry(cents(lines[i]['price']))}'),
              onTap: () => item(i), leading: const Icon(Icons.edit_outlined),
              trailing: IconButton(tooltip: 'Satırı kaldır', icon: const Icon(Icons.remove_circle_outline),
                onPressed: () => refresh(() => lines.removeAt(i)))),
            OutlinedButton.icon(onPressed: () => item(), icon: const Icon(Icons.add), label: const Text('Ürün ekle')),
            const SizedBox(height: 12),
            SegmentedButton<String>(segments: const [
              ButtonSegment(value:'Nakit',label:Text('Nakit')),
              ButtonSegment(value:'Kart',label:Text('Kart')),
            ],selected:{method}, onSelectionChanged: (v) => refresh(() => method = v.single)),
            const SizedBox(height: 14),
            TextField(maxLength: 250, decoration: const InputDecoration(labelText:'Kayıt nedeni'),
              onChanged: (s) => refresh(() => reason = s.trim())),
            if (original != null) Text('Önceki tutar · ${formatTry(orderTotalCents(original))}'),
            Text('Toplam · ${formatTry(total)}', style: Theme.of(ctx).textTheme.titleLarge),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(onPressed: total <= 0 || reason.isEmpty ? null : () {
            if (edit((db) => recordHistory(db,original: original,day: day,time: hour,
                table: table,method: method,lines: lines,reason: reason))) Navigator.pop(ctx,day);
          },child: const Text('Kaydı onayla')),
        ],
      );
    }));
}

bool canRedateSale(Json order) =>
    const {'Gel-Al', 'Masa'}.contains(order['source']) &&
    order['closed'] == true && order['cancelled'] != true &&
    order['terminalPending'] == null && order['platformPackageId'] == null &&
    order['id'] is int && DateTime.tryParse('${order['createdAt']}') != null &&
    asMaps(order['batches']).isNotEmpty &&
    orderTotalCents(order) > 0 && orderPaidCents(order) == orderTotalCents(order) &&
    asMaps(order['payments']).every((p) =>
        const {'Nakit', 'Kart'}.contains(p['method']) &&
        p['reversed'] != true && asMaps(p['refunds']).isEmpty);

String _saleClock(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 3)).toIso8601String().substring(11, 16);

/// Shift the sale timeline, never its actual settlement or cash-session records.
void redateSale(Json db, Json expected, String day, String time, String reason,
    {DateTime? now}) {
  final clock = (now ?? DateTime.now()).toUtc();
  if (!validBusinessDate(day) || day.compareTo('2000-01-01') < 0 ||
      !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time) ||
      reason.trim().isEmpty || reason.length > 250) {
    throw const FormatException('Geçerli tarih, saat ve değişiklik nedeni girin.');
  }
  final id = expected['id'];
  if (id is! int) throw const FormatException('Sipariş bulunamadı.');
  final live = mutableOrder(db, id);
  if (live == null || jsonEncode(live) != jsonEncode(expected) ||
      !canRedateSale(live) || protectedSale(db, id)) {
    throw const FormatException('Kayıt değişti veya korumalı. Siparişi yeniden açın.');
  }
  final order = copyJson(live);
  final before = DateTime.parse(order['createdAt'] as String).toUtc();
  final oldDay = istanbulDay(before);
  final oldTime = _saleClock(before);
  if (oldDay == day && oldTime == time) {
    throw const FormatException('Farklı bir tarih veya saat seçin.');
  }
  final target = DateTime.parse('${day}T$time:00+03:00').toUtc();
  final delta = target.difference(before);
  if (target.isAfter(clock)) throw const FormatException('İleri tarih seçilemez.');
  DateTime shifted(Object? raw) {
    final date = DateTime.tryParse('$raw');
    if (date == null) throw const FormatException('Sipariş saati okunamadı.');
    final result = date.toUtc().add(delta);
    if (result.isAfter(clock)) {
      throw const FormatException('Teslim veya kapanış geleceğe taşınamaz. Daha erken bir saat seçin.');
    }
    return result;
  }

  for (final key in ['serviceStartedAt', 'readyAt', 'deliveredAt', 'closedAt']) {
    if (order[key] != null) order[key] = shifted(order[key]).toIso8601String();
  }
  for (final batch in (order['batches'] as List).cast<Map>()) {
    final at = shifted(batch['createdAt'] ?? order['createdAt']);
    batch['createdAt'] = at.toIso8601String();
    batch['time'] = _saleClock(at);
  }
  order['createdAt'] = target.toIso8601String();
  order['created'] = time;
  final oldNumber = displayOrderNumber(live);
  if (day != oldDay) {
    order.remove('dailyNumber');
    order.remove('numberDay');
    // Number only the moved order. Leave unrelated legacy rows untouched.
    assignDailyNumbers({
      'orders': [
        for (final o in asMaps(db['orders']))
          if (o['id'] != id && o['numberDay'] == day && o['dailyNumber'] is int) o,
        order,
      ],
      'trendyolGoOrders': asMaps(db['trendyolGoOrders']),
    });
  }
  (order.putIfAbsent('events', () => <dynamic>[]) as List).add(
    '${clock.toIso8601String()} · Kasa (PC) · Sipariş tarihi değiştirildi · '
    '$oldDay $oldTime #$oldNumber → $day $time #${displayOrderNumber(order)} · '
    'Tahsilat zamanı korundu · ${reason.trim()}');
  live..clear()..addAll(order);
}

Future<String?> changeSaleDate(BuildContext context, Json original,
    bool Function(void Function(Json)) edit) {
  final snapshot = copyJson(original);
  final before = DateTime.parse(snapshot['createdAt'] as String);
  final initial = istanbulDay(before);
  var day = initial;
  var time = _saleClock(before);
  var reason = '';
  String? error;
  return showDialog<String>(context: context, barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
      return AlertDialog(
        title: const Text('Sipariş Tarihini Değiştir'),
        content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('#${displayOrderNumber(snapshot)} · $initial ${_saleClock(before)} · '
                '${formatTry(orderTotalCents(snapshot))}'),
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 8, children: [
              OutlinedButton.icon(icon: const Icon(Icons.calendar_month),
                label: Text(day), onPressed: () async {
                  final today = DateTime.parse(istanbulDay(DateTime.now()));
                  final first = DateTime(2000);
                  final d = DateTime.parse(day);
                  final picked = await showDatePicker(context: ctx, firstDate: first,
                    lastDate: today, initialDate: d.isBefore(first) || d.isAfter(today) ? today : d);
                  if (picked != null && ctx.mounted) refresh(() {
                    day = picked.toIso8601String().substring(0,10);
                    error = null;
                  });
                }),
              OutlinedButton.icon(icon: const Icon(Icons.schedule),
                label: Text(time), onPressed: () async {
                  final picked = await showTimePicker(context: ctx,
                    initialTime: TimeOfDay(hour: int.parse(time.substring(0,2)),
                      minute: int.parse(time.substring(3))),
                    builder: (c, child) => MediaQuery(
                      data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!));
                  if (picked != null && ctx.mounted) refresh(() {
                    time = '${picked.hour.toString().padLeft(2,'0')}:${picked.minute.toString().padLeft(2,'0')}';
                    error = null;
                  });
                }),
            ]),
            const SizedBox(height: 12),
            const Text('Türkiye saati · Satış ve teslim saatleri birlikte kaydırılır. '
                'Kasa ve tahsilat zamanı değişmez. Gel-Al cirosu tahsilat gününde kalır. Yeni fiş basılmaz.'),
            if (day != initial) const Text('Yeni gün için yeni sipariş numarası verilir.',
              style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            TextField(maxLength: 250, decoration: const InputDecoration(labelText: 'Değişiklik nedeni'),
              onChanged: (s) => refresh(() => reason = s.trim())),
            if (error != null) Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(onPressed: reason.isEmpty || (day == initial && time == _saleClock(before))
              ? null : () {
            String? issue;
            final ok = edit((db) {
              try {
                redateSale(db, snapshot, day, time, reason);
              } on FormatException catch (e) {
                issue = e.message;
                rethrow;
              }
            });
            if (ok) {
              Navigator.pop(ctx, day);
            } else {
              refresh(() => error = issue ?? 'Kaydedilemedi. Siparişi yeniden açın.');
            }
          }, child: const Text('Tarihi Kaydet')),
        ],
      );
    }));
}
