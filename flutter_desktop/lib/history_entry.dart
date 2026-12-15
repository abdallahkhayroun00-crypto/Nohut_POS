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
