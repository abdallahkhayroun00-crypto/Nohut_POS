import 'package:flutter/material.dart';

import 'notice.dart';
import 'pos_logic.dart';
import 'staff_stats.dart';
import 'order_reporting.dart';

/// Non-actionable acknowledgment dialog for a new order sent from a staff
/// phone. No acceptance, preparation, or cancellation workflows are here.
class StaffOrderPopup extends StatelessWidget {
  const StaffOrderPopup({
    super.key,
    required this.notice,
    required this.order,
    required this.onOpen,
    required this.onDismiss,
  });

  final Json notice;
  final Json? order;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final isExtra = notice['action'] == 'Ek sipariş';
    final place = notice['table'] == null
        ? 'Gel-Al' : 'Masa ${notice['table']}';
    final batches = order == null ? <Json>[] : asMaps(order!['batches']);
    // An extra order notice displays the most recent staff-submitted batch.
    final lines = batches.isEmpty ? <Json>[] : asMaps(batches.last['lines']);
    final added = lines.fold<int>(0, (n, l) => n + cents(l['price']) * ((l['qty'] as num?)?.toInt() ?? 1));
    final when = DateTime.tryParse('${notice['at'] ?? ''}')?.toLocal();
    final at = when == null ? null : '${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}';
    final width = MediaQuery.sizeOf(context).width;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 10),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      title: NoticeTitle(place, icon: Icons.notifications_active_outlined,
        kicker: isExtra ? 'PERSONELDEN EK SİPARİŞ' : 'PERSONELDEN YENİ SİPARİŞ',
        tone: isExtra ? NoticeTone.warning : NoticeTone.ask),
      content: SizedBox(
        width: width < 550 ? width - 95 : 470,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                StaffFace('${notice['staff'] ?? ''}', size: 40, gap: 10),
                Expanded(child: Text(
                  'Personel: ${notice['staff'] ?? '—'}'
                  '${order == null ? '' : ' · Sipariş #${displayOrderNumber(order!)}'}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                )),
              ]),
              const SizedBox(height: 8),
              const Divider(),
              if (lines.isEmpty)
                const Text('Sipariş kaydedildi. Ayrıntılar için açın.'),
              for (final line in lines)
                NoticeItem(
                  '${line['qty'] ?? 1} × ${line['name'] ?? line['productKey'] ?? 'Ürün'}'
                  '${(line['note'] ?? '').toString().trim().isEmpty ? '' : ' · ${line['note']}'}',
                  trailing: line['price'] == null ? null
                    : formatTry(cents(line['price']) * ((line['qty'] as num?)?.toInt() ?? 1)),
                ),
              if (order != null) NoticeDetails([
                if (at != null) 'Saat: $at',
                if (isExtra) 'Bu ekleme: ${formatTry(added)}',
                'Hesap toplamı: ${formatTry(orderTotalCents(order!))}',
              ].join('\n')),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: onDismiss,
          child: const Text('Tamam'),
        ),
        FilledButton.icon(
          onPressed: onOpen,
          icon: const Icon(Icons.receipt_long_outlined),
          label: const Text('Siparişi Aç'),
        ),
      ],
    );
  }
}
