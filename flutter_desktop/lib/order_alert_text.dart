import 'pos_logic.dart';

/// What a new-order alert says on the phones (owner 2026-12-22): every
/// product with its quantity and notes, then the total. One detail per line;
/// the phone card reads this layout back. The cloud builds the same text for
/// Trendyol orders (nohut_private.order_alert_text).
String orderAlertText(List<Json> lines, {required int? totalCents, String customerNote = '', required String who}) {
  String one(Object? v, int max) {
    final t = '${v ?? ''}'.trim().replaceAll(RegExp(r'\s+'), ' ');
    return t.length <= max ? t : String.fromCharCodes(t.runes.take(max));
  }
  String join(Object? v) => v is List ? one(v.join(', '), 120) : '';
  final note = one(customerNote, 200);
  final head = [
    for (final l in lines.take(12)) ...[
      '${l['qty'] ?? 1}× ${one(l['name'] ?? 'Ürün', 60)}',
      for (final c in asMaps(l['components']))
        '– ${[one(c['name'], 60), if (join(c['removed']).isNotEmpty) 'Çıkar: ${join(c['removed'])}', if (one(c['note'], 80).isNotEmpty) one(c['note'], 80)].join(' · ')}',
      if (join(l['options']).isNotEmpty) '– ${join(l['options'])}',
      if (join(l['extras']).isNotEmpty) '– Ekstra: ${join(l['extras'])}',
      if (join(l['removed']).isNotEmpty) '– Çıkar: ${join(l['removed'])}',
      if (one(l['note'], 120).isNotEmpty) 'Not: ${one(l['note'], 120)}',
    ],
    if (lines.length > 12) '+${lines.length - 12} ürün daha',
    if (note.isNotEmpty) 'Müşteri notu: $note',
  ].join('\n');
  final total = [if (totalCents != null) 'Toplam ${formatTry(totalCents)}', if (who.isNotEmpty) who].join(' · ');
  final room = 940 - total.length;
  return [if (head.isNotEmpty) head.length <= room ? head : '${String.fromCharCodes(head.runes.take(room ~/ 2 + 200))}…', total].join('\n');
}

/// The lines a staff notice is about: the whole first round, or only what was
/// added last when the notice was written.
String staffOrderAlertText(Json state, Json notice) {
  final who = '${notice['staff'] ?? ''}';
  final order = asMaps(state['orders']).where((o) => o['id'] == notice['orderId']).firstOrNull;
  final at = DateTime.tryParse('${notice['at'] ?? ''}');
  final rounds = order == null ? <Json>[] : [
    for (final b in asMaps(order['batches']))
      if (at == null || DateTime.tryParse('${b['createdAt'] ?? ''}')?.isAfter(at) != true) b,
  ];
  if (rounds.isEmpty) return who;
  final lines = [
    for (final l in asMaps((notice['action'] == 'Ek sipariş' ? rounds.last : rounds.first)['lines']))
      if (l['voided'] != true && l['correction'] != true) l,
  ];
  if (lines.isEmpty) return who;
  return orderAlertText(lines, who: who,
      totalCents: lines.fold<int>(0, (n, l) => n + cents(l['price']) * ((l['qty'] as num?)?.toInt() ?? 1)));
}
