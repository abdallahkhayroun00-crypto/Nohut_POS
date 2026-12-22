import 'campaign_menu.dart';
import 'pos_logic.dart';
import 'product_customization.dart';

/// The cart a phone sends (product ids, quantities, options) as order lines
/// with the menu's own names and prices. Used for orders and for a
/// reservation's pre-order.
List<Json> phoneCartLines(Json s, Object? raws) {
  if (raws is! List ||
      raws.isEmpty ||
      raws.length > 200) {
    throw const FormatException('Ürün seçin');
  }
  if (asMaps(raws).length != raws.length) {
    throw const FormatException('Geçersiz ürün satırı');
  }
  final lines = <Json>[];
  for (final row in asMaps(raws)) {
    final p = row['customItem'] == true
        ? prepareInternalItem(s, row)
        : orderingProducts(s)
              .where(
                (p) =>
                    p['id'] == row['productId'] &&
                    p['price'] is num &&
                    p['active'] != false,
              )
              .firstOrNull;
    if (row['expectedPriceCents'] != null &&
        (p == null || row['expectedPriceCents'] != cents(p['price']))) {
      throw const FormatException('Ürün fiyatı değişti. Sepeti güncelleyin.');
    }
    if (p == null ||
        row['qty'] is! int ||
        (row['qty'] as int) < 1 ||
        (row['qty'] as int) > 1000 ||
        (row['removed'] != null &&
            (row['removed'] is! List ||
                (row['removed'] as List).any((v) => v is! String)))) {
      throw const FormatException('Ürün / adet / malzeme geçersiz');
    }
    if ((row['note'] != null && row['note'] is! String) ||
        '${row['note'] ?? ''}'.length > 500) {
      throw const FormatException('Not çok uzun');
    }
    lines.add({
      if (row['customItem'] == true) 'customItem': true,
      if (p['campaignId'] != null) ...{
        'campaignId': p['campaignId'],
        'components': mergeCampaignComponents(
          asMaps(p['components']),
          row['components'],
        ),
      },
      'productId': p['id'],
      'productKey': p['name'],
      'name': p['name'],
      'price': p['price'],
      'qty': row['qty'],
      'removed': row['removed'] ?? [],
      'note': row['note'] ?? '',
    });
  }
  for (var i = 0; i < lines.length; i++) {
    final raw = asMaps(raws)[i];
    if (raw['adjustmentCents'] != null && raw['adjustmentCents'] is! int)
      throw const FormatException('Fiyat farkı geçersiz');
    applyLineCustomization(
      lines[i],
      raw['adjustmentCents'] as int? ?? 0,
      '${lines[i]['note']}',
      (lines[i]['removed'] as List).cast<String>(),
    );
  }
  return lines;
}
