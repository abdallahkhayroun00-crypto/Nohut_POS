import 'pos_logic.dart';
import 'order_reporting.dart';

/// Private contacts are persisted in the laptop's local SQLite snapshot.
String customerPhoneKey(String value) =>
    value.replaceAll(RegExp(r'[^0-9]'), '');

/// Same subscriber for `+90 537…`, `90537…` and `0537…`: Turkish numbers
/// compare on their last ten digits, others on every digit.
bool samePhone(String a, String b) {
  final x = customerPhoneKey(a), y = customerPhoneKey(b);
  if (x.isEmpty || y.isEmpty) return false;
  if (x.length >= 10 && y.length >= 10) return x.substring(x.length - 10) == y.substring(y.length - 10);
  return x == y;
}

String customerNameKey(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

List<Json> savedCustomers(Json state) => asMaps(state['customers']);

/// Returns the stable customer ID. Different nonempty phone numbers never
/// merge merely because two customers share a name.
int savePickupCustomer(
  Json state, {
  required String name,
  required String phone,
  int? existingId,
}) {
  final cleanName = name.trim();
  final cleanPhone = phone.trim();
  if (cleanName.isEmpty || cleanName.length > 120 || cleanPhone.length > 40) {
    throw const FormatException('Geçerli müşteri adı gerekli.');
  }
  final phoneKey = customerPhoneKey(cleanPhone);
  final customers = state.putIfAbsent('customers', () => <dynamic>[]) as List;
  Map? match;
  for (final item in customers) {
    if (item is! Map) continue;
    if (existingId != null && item['id'] == existingId) {
      match = item;
      break;
    }
    if (phoneKey.isNotEmpty && samePhone(cleanPhone, (item['phone'] ?? '').toString())) {
      match = item;
      break;
    }
  }
  if (match != null) {
    match['name'] = cleanName;
    if (cleanPhone.isNotEmpty) match['phone'] = cleanPhone;
    match['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    return match['id'] as int;
  }
  final nextId = asMaps(customers).fold<int>(
        0, (maxId, item) => item['id'] is int && (item['id'] as int) > maxId
            ? item['id'] as int : maxId,
      ) + 1;
  customers.add({
    'id': nextId,
    'name': cleanName,
    'phone': cleanPhone,
    'createdAt': DateTime.now().toUtc().toIso8601String(),
  });
  return nextId;
}

/// The order keeps a snapshot of contact information and a verified customer ID.
Json linkedPickupCustomer(Json state, Json draft) {
  final result = <String, dynamic>{
    'name': (draft['name'] ?? '').toString().trim(),
    'phone': (draft['phone'] ?? '').toString().trim(),
    'time': (draft['time'] ?? '').toString().trim(),
  };
  if (draft['id'] is int && savedCustomers(state).any(
      (customer) => customer['id'] == draft['id'])) {
    result['id'] = draft['id'];
  }
  if (draft['saveCustomer'] == true) {
    result['id'] = savePickupCustomer(
      state,
      name: result['name'] as String,
      phone: result['phone'] as String,
      existingId: result['id'] as int?,
    );
  }
  return result;
}


/* Associates an already-created, still-unpaid Gel-Al order with a customer.
 * Never modifies the original products, payments or creation timestamp.
 * Explicit cashier confirmation is required; no name-only auto matching. */
void linkLegacyPickupOrder(
  Json state, {
  required int orderId,
  int? existingCustomerId,
  String? newCustomerName,
  String newCustomerPhone = '',
}) {
  final order = mutableOrder(state, orderId);
  if (order == null || order['source'] != 'Gel-Al' ||
      order['cancelled'] == true || orderDueCents(order) <= 0) {
    throw const FormatException('Yalnızca açık Gel-Al siparişleri eşleştirilebilir.');
  }
  final oldCustomer = order['customer'] is Map
      ? Map<String, dynamic>.from(order['customer'] as Map)
      : <String, dynamic>{};
  if (oldCustomer['id'] is int &&
      savedCustomers(state).any((c) => c['id'] == oldCustomer['id'])) {
    throw const FormatException('Bu sipariş zaten kayıtlı müşteriye bağlı.');
  }
  if ((existingCustomerId != null) == (newCustomerName != null)) {
    throw const FormatException('Kayıtlı veya yeni müşteri seçin.');
  }
  final id = existingCustomerId ?? savePickupCustomer(
    state, name: newCustomerName!, phone: newCustomerPhone);
  final customer = savedCustomers(state)
      .where((c) => c['id'] == id).firstOrNull;
  if (customer == null) {
    throw const FormatException('Seçilen müşteri bulunamadı.');
  }
  final stamp = DateTime.now().toUtc().toIso8601String();
  (order.putIfAbsent('customerLinkHistory', () => <dynamic>[]) as List).add({
    'at': stamp,
    'previous': oldCustomer,
    'customerId': id,
    'by': 'Kasa (PC)',
  });
  order['customer'] = <String, dynamic>{
    ...oldCustomer,
    'id': id,
    'name': (customer['name'] ?? '').toString(),
    'phone': (customer['phone'] ?? '').toString(),
  };
  (order.putIfAbsent('events', () => <dynamic>[]) as List).add(
    'Müşteri kaydı ile eşleştirildi · ' +
    (customer['name'] ?? '').toString() + ' · ' + stamp,
  );
}

/// The editable account date is distinct from the original order/receipt
/// timestamp. Legacy accounts use their original Istanbul business day.
String pickupAccountDate(Json order) {
  final corrected = order['accountDate'];
  if (corrected is String && validBusinessDate(corrected)) return corrected;
  final created = DateTime.tryParse('${order['createdAt']}');
  return created == null ? '' : istanbulDay(created);
}

/// Primary Windows only. Compare the reviewed date and reject stale/settled
/// accounts. The fixed-format event is a commercial audit; the reason stays
/// local (it may contain personal information).
void correctPickupAccountDate(Json state, {
  required int orderId,
  required String expectedDate,
  required String date,
  required String reason,
  DateTime? now,
}) {
  final clock = (now ?? DateTime.now()).toUtc();
  final order = mutableOrder(state, orderId);
  if (order == null || order['source'] != 'Gel-Al' ||
      order['cancelled'] == true || order['closed'] == true ||
      orderDueCents(order) <= 0 || pickupAccountDate(order) != expectedDate) {
    throw const FormatException('Açık hesap değişti. Listeyi yenileyin.');
  }
  final why = reason.trim();
  if (!validBusinessDate(date) || date.compareTo(istanbulDay(clock)) > 0 ||
      date.compareTo('2000-01-01') < 0 || why.isEmpty || why.length > 250) {
    throw const FormatException('Geçerli tarih ve açıklama gerekli.');
  }
  if (date == expectedDate) return;
  final stamp = clock.toIso8601String();
  order['accountDate'] = date;
  (order.putIfAbsent('accountDateHistory', () => <dynamic>[]) as List).add({
    'before': expectedDate, 'after': date, 'at': stamp,
    'by': 'Kasa (PC)', 'reason': why,
  });
  (order.putIfAbsent('events', () => <dynamic>[]) as List).add(
    'Açık hesap tarihi düzeltildi · $expectedDate → $date · Kasa (PC) · $stamp',
  );
}

/// ID first, then phone for legacy orders. Anonymous name-only accounts
/// are never silently merged; two different customers can share a name.
String pickupAccountKey(Json order, Json state) {
  final person = order['customer'];
  if (person is! Map) return 'order:' + order['id'].toString();
  final id = person['id'];
  if (id is int) return 'id:' + id.toString();
  final phone = customerPhoneKey((person['phone'] ?? '').toString());
  if (phone.isNotEmpty) {
    for (final saved in savedCustomers(state)) {
      if (customerPhoneKey((saved['phone'] ?? '').toString()) == phone) {
        return 'id:' + saved['id'].toString();
      }
    }
    return 'phone:' + phone;
  }
  return 'order:' + order['id'].toString();
}

/// Corrects the name (and phone) of an open account (owner 2026-12-23): the
/// saved customer and every open order of the account show the new one.
/// Amounts, products and payments stay as they are.
void renamePickupAccount(Json state, String key, {required String name, required String phone}) {
  final clean = name.trim(), number = phone.trim();
  if (clean.isEmpty || clean.length > 120 || number.length > 40) throw const FormatException('Geçerli müşteri adı gerekli.');
  final account = pickupOpenAccounts(state).where((a) => a.key == key).firstOrNull;
  if (account == null) throw const FormatException('Açık hesap değişti. Listeyi yenileyin.');
  final id = key.startsWith('id:') ? int.tryParse(key.substring(3)) : null;
  if (savedCustomers(state).any((c) => c['id'] != id && samePhone(number, '${c['phone'] ?? ''}'))) {
    throw const FormatException('Bu telefon başka bir kayıtlı müşteride var.');
  }
  final stamp = DateTime.now().toUtc().toIso8601String();
  for (final c in (state['customers'] as List? ?? const []).whereType<Map>()) {
    if (id == null || c['id'] != id) continue;
    c..['name'] = clean..['phone'] = number..['updatedAt'] = stamp;
  }
  for (final o in account.orders) {
    final order = mutableOrder(state, o['id'] as int)!;
    final person = order['customer'];
    order['customer'] = <String, dynamic>{if (person is Map) ...person.cast<String, dynamic>(), 'name': clean, 'phone': number};
    (order.putIfAbsent('events', () => <dynamic>[]) as List).add('Müşteri adı düzeltildi · Kasa (PC) · $stamp');
  }
}

class PickupAccount {
  const PickupAccount({
    required this.key,
    required this.name,
    required this.phone,
    required this.orders,
    required this.dueCents,
  });
  final String key, name, phone;
  final List<Json> orders;
  final int dueCents;
}

/// Balances derive from authoritative order payments; no duplicate debt ledger.
List<PickupAccount> pickupOpenAccounts(Json state) {
  final grouped = <String, List<Json>>{};
  for (final order in asMaps(state['orders'])) {
    if (order['source'] != 'Gel-Al' || order['cancelled'] == true ||
        orderDueCents(order) <= 0) continue;
    grouped.putIfAbsent(pickupAccountKey(order, state), () => <Json>[])
        .add(order);
  }
  final accounts = <PickupAccount>[];
  for (final entry in grouped.entries) {
    final orders = entry.value
      ..sort((a, b) {
        final date = pickupAccountDate(b).compareTo(pickupAccountDate(a));
        return date != 0 ? date : '${b['createdAt']}'.compareTo('${a['createdAt']}');
      });
    final first = orders.first['customer'] is Map
        ? orders.first['customer'] as Map : <String, dynamic>{};
    final customer = entry.key.startsWith('id:')
        ? savedCustomers(state).where((c) =>
            'id:' + c['id'].toString() == entry.key).firstOrNull
        : null;
    final name = (customer?['name'] ?? first['name'] ?? '').toString().trim();
    accounts.add(PickupAccount(
      key: entry.key,
      name: name.isEmpty ? 'İsimsiz Gel-Al' : name,
      phone: (customer?['phone'] ?? first['phone'] ?? '').toString(),
      orders: orders,
      dueCents: orders.fold<int>(0, (sum, order) =>
          sum + orderDueCents(order)),
    ));
  }
  accounts.sort((a, b) {
    final date = pickupAccountDate(b.orders.first)
        .compareTo(pickupAccountDate(a.orders.first));
    return date != 0 ? date : '${b.orders.first['createdAt']}'
        .compareTo('${a.orders.first['createdAt']}');
  });
  return accounts;
}


/// One non-fiscal statement for every unpaid order of a customer, even when
/// the orders are on different days (Açık Hesaplar › Toplu Hesap Fişi). It
/// only prints: no payment is recorded and no order changes.
String accountStatementText(PickupAccount account, {DateTime? now}) {
  String day(String iso) {
    final p = iso.split('-');
    return p.length == 3 ? '${p[2]}.${p[1]}.${p[0]}' : iso;
  }
  final orders = [...account.orders]..sort((a, b) {
    final d = pickupAccountDate(a).compareTo(pickupAccountDate(b));
    return d != 0 ? d : displayOrderNumber(a).compareTo(displayOrderNumber(b));
  });
  final total = orders.fold<int>(0, (n, o) => n + orderTotalCents(o)),
      paid = orders.fold<int>(0, (n, o) => n + orderPaidCents(o)),
      due = orders.fold<int>(0, (n, o) => n + orderDueCents(o));
  return [
    'NOHUT FALAFEL · HESAP ÖZETİ',
    'MALİ FİŞ DEĞİLDİR',
    'Açık Hesap · ${account.name}',
    if (account.phone.isNotEmpty) account.phone,
    '${orders.length} ödenmemiş sipariş',
    receiptStamp((now ?? DateTime.now()).toUtc().toIso8601String()),
    for (final o in orders) ...[
      '---',
      'Sipariş #${displayOrderNumber(o)} · ${day(pickupAccountDate(o))}',
      for (final line in activeLines(o))
        '${line['qty'] ?? 1} × ${line['name'] ?? line['productKey'] ?? 'Ürün'} · '
            '${formatTry(cents(line['price']) * ((line['qty'] as num?)?.toInt() ?? 1))}',
      if (orderDiscountPercent(o) > 0)
        '  İndirim %${orderDiscountPercent(o)} ${formatTry(-orderDiscountCents(o))}',
      if (orderPaidCents(o) > 0) '  Ödenen ${formatTry(orderPaidCents(o))}',
      'Sipariş kalanı ${formatTry(orderDueCents(o))}',
    ],
    '---',
    'Toplam ${formatTry(total)}',
    if (paid > 0) 'Ödenen ${formatTry(paid)}',
    'Kalan ${formatTry(due)}',
  ].join('\n');
}

/// Named open accounts for the phones (owner 2026-12-22): amounts and order
/// ids only. An account is addressed by one of its order ids, so neither the
/// phone number nor a key made of it ever leaves this computer.
List<Json> openAccountRows(Json state) => [
  for (final a in pickupOpenAccounts(state))
    if (a.name != 'İsimsiz Gel-Al')
      {
        'name': a.name, 'dueCents': a.dueCents,
        'orders': [
          for (final o in a.orders)
            {'id': o['id'], 'number': displayOrderNumber(o), 'date': pickupAccountDate(o), 'dueCents': orderDueCents(o)},
        ],
      },
];

PickupAccount? accountOfOrder(Json state, int orderId) => pickupOpenAccounts(state)
    .where((a) => a.orders.any((o) => o['id'] == orderId)).firstOrNull;

/// The customer of a new Gel-Al order that a phone puts on an existing open
/// account. An account that is only a name becomes a saved customer first, so
/// both orders are one account.
Json joinOpenAccount(Json state, int orderId, String time) {
  final account = accountOfOrder(state, orderId);
  if (account == null || account.name == 'İsimsiz Gel-Al') {
    throw const FormatException('Açık hesap değişti. Listeyi yenileyin.');
  }
  var id = account.key.startsWith('id:') ? int.parse(account.key.substring(3)) : null;
  if (id == null) {
    id = savePickupCustomer(state, name: account.name, phone: account.phone);
    for (final o in account.orders) {
      linkLegacyPickupOrder(state, orderId: o['id'] as int, existingCustomerId: id);
    }
  }
  final saved = savedCustomers(state).firstWhere((c) => c['id'] == id);
  return {'id': id, 'name': '${saved['name'] ?? ''}', 'phone': '${saved['phone'] ?? ''}', 'time': time};
}
