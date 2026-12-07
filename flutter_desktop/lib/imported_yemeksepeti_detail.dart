import 'package:flutter/material.dart';

import 'brand.dart';
import 'pos_logic.dart';

String importedYemeksepetiProducts(Json row) {
  final details = row['reportDetails'];
  final products = details is Map ? details['products'] : null;
  return products is String ? products : '';
}

/// Read-only original report facts; no live order, print or payment action.
Future<void> showImportedYemeksepetiDetails(BuildContext context, String day, Json row) =>
  showDialog<void>(context: context, builder: (ctx) {
    final details = row['reportDetails'];
    final facts = details is Map ? details : const <String, dynamic>{};
    final cancelled = row['status'] == 'cancelled';
    final products = importedYemeksepetiProducts(row);
    const labels = <String, String>{
      'deliveryType': 'Teslimat türü',
      'paymentType': 'Ödeme Türü',
      'paymentMethod': 'Ödeme Yöntemi',
      'acceptedAt': 'Kabul Edilme Zamanı',
      'readyAt': 'Hazır Olma Zamanı',
      'courierArrivedAt': 'Kuryenin Restorana Yaklaştığı Zamanı',
      'deliveredAt': 'Teslim Edilme Zamanı',
      'cancelledAt': 'İptal Edilme Zamanı',
      'commissionCents': 'Komisyon',
      'taxFeeCents': 'Vergi ücreti',
      'discountCents': 'Toplam indirim',
      'waitingFeeCents': 'Sipariş Bekleme Gecikme Bedeli',
      'cancellationFeeCents': 'Önlenebilir iptal ücreti',
    };
    Widget fact(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(label, style: const TextStyle(color: NohutBrand.muted))),
        const SizedBox(width: 12),
        Flexible(child: Text(value, textAlign: TextAlign.right,
          style: const TextStyle(fontWeight: FontWeight.w600))),
      ]),
    );
    return AlertDialog(
      title: const Text('Yemeksepeti · Sipariş Detayı'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText('${row['id']}', style: const TextStyle(fontWeight: FontWeight.w800)),
          fact('Tarih / Saat', '$day ${row['time']}'),
          fact('Durum', cancelled ? 'İptal Edildi' : 'Teslim Edildi'),
          const Divider(),
          const Text('Sipariş ürünleri', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (products.isEmpty)
            const Text('Ürün bilgisi yok. Orijinal orderDetails CSV ile yeniden aktarılabilir.',
              style: TextStyle(color: NohutBrand.muted))
          else SelectableText(products, key: const ValueKey('imported-yemeksepeti-products')),
          const Divider(height: 24),
          fact('Brüt (Ara Toplam)', formatTry(row['grossCents'] as int)),
          fact('Bildirilen net (Tahmini Kazanç)',
            cancelled || row['netCents'] is! int ? '—' : formatTry(row['netCents'] as int)),
          for (final entry in labels.entries)
            if (facts[entry.key] is String || facts[entry.key] is int)
              fact(entry.value, facts[entry.key] is int
                ? formatTry(facts[entry.key] as int) : facts[entry.key] as String),
          const SizedBox(height: 12),
          const Text('Veriler CSV bildiriminden alınmıştır. Tahmini kazanç banka ödemesi değildir.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
        ],
      ))),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Kapat'))],
    );
  });
