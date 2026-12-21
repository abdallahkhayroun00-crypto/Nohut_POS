/// Allowlisted commercial facts only. No external calls, raw payloads,
/// credentials, customer directory or bank-settlement inference.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as hash;

import 'cloud_finance_serializer.dart';
import 'order_reporting.dart' show istanbulDay;
import 'sync_outbox.dart';
import 'sync_worker.dart';
import 'trendyol_go_readonly.dart' show tgoCountsAsSale;

String _text(Object? v, {bool required = false}) {
  if (v is! String || (required && v.isEmpty))
    throw const FormatException('Platform text required');
  return v;
}

int _int(Object? v) {
  if (v is! int || v < 0 || v > 9007199254740991)
    throw const FormatException('Platform integer required');
  return v;
}

String _stamp(Object? v) {
  final s = _text(v);
  if (DateTime.tryParse(s) == null ||
      !RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(s))
    throw const FormatException('Platform absolute timestamp required');
  return s;
}

List<String> _strings(Object? v) {
  if (v == null) return [];
  if (v is! List || v.any((x) => x is! String))
    throw const FormatException('Platform string list required');
  return v.cast<String>();
}

Map<String, Object?> serializeTgoOrder(
  Map<String, dynamic> source,
  CloudIdentityMap ids,
  String stamp,
) {
  if (source['source'] != 'Trendyol Go')
    throw const FormatException('Platform source mismatch');
  final supplier = _text(source['supplierId'], required: true),
      store = _text(source['storeId'], required: true),
      package = _text(source['packageId'], required: true);
  final sourceKey = '$supplier:$store:$package';
  if([supplier,store,package].any((s)=>!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(s)))throw const FormatException('Unsupported platform identity');
  final orderId = ids.id('tgo_order', [supplier, store, package]),
      record = ids.id('tgo_record', [supplier, store, package]);
  final complete = source['lineFacts'] is List;
  final raw = complete ? source['lineFacts'] : source['lines'];
  if (raw is! List || raw.any((r) => r is! Map))
    throw const FormatException('Platform line facts required');
  final lines = <Map<String, Object?>>[];
  for (var i = 0; i < raw.length; i++) {
    final line = raw[i] as Map;
    lines.add({
      'ordinal': i,
      'label': _text(line['name']),
      'qty': _int(line['qty']),
      'original_qty': complete ? line['originalQty'] : null,
      'quantity_known': complete ? line['quantityKnown'] : false,
      'unit_price_kurus': _int(line['unitPriceCents']),
      'unit_price_known': complete ? line['unitPriceKnown'] : null,
      'item_ids': _strings(line['itemIds']),
      'cancelled_item_ids': _strings(line['cancelledItemIds']),
      'options': _strings(line['options']),
      'removed': _strings(line['removed']),
      'extras': _strings(line['extras']),
    });
  }
  final created = _stamp(source['createdAt']),
      status = _text(source['status'], required: true);
  final header = <String, Object?>{
    'external_order_reference': source['orderId'],
    'order_number': _text(source['orderNumber'], required: true),
    'order_code': source['orderCode'],
    'status': status,
    'created_at': created,
    'modified_at': _stamp(source['modifiedAt']),
    'total_kurus': _int(source['totalCents']),
    'total_known': source['totalKnown'],
    'payment_type': source['paymentType'],
    'cancel_reason': source['cancelReason'],
    'preparation_minutes': source['preparationMinutes'],
    'pickup': source['pickup'] ?? false,
    'test_package': source['testPackage'] ?? false,
    'sales_eligible': tgoCountsAsSale(source),
    'daily_number': source['dailyNumber'],
    'number_day': source['numberDay'],
    'customer_note': source['customerNote'] ?? '',
    'delivery_type': source['deliveryType'],
    'app_name': source['appName'],
    'pickup_eta_state': source['pickupEtaState'],
    'delivery_eta': source['deliveryEta'],
    'courier_nearby': source['courierNearby'],
    'courier_eta_from': source['courierEtaFrom'],
    'courier_eta_to': source['courierEtaTo'],
    'kitchen_print_state': source['kitchenPrintState'],
    'kitchen_queued_at': source['kitchenQueuedAt'],
    'package_item_ids': _strings(source['packageItemIds']),
    'source_complete': complete,
    'line_count': lines.length,
    'privacy': 'customer_contact_redacted',
  };
  final definition = canonicalJson({'header': header, 'lines': lines});
  final version = ids.id('tgo_commercial_version', [record, definition]);
  final rows = <Map<String, Object?>>[];
  void add(String table, Map<String, Object?> data) =>
      rows.add({'table': table, 'data': data});
  add('orders', {
    'order_id': orderId,
    'local_order_id': 'platform:trendyol:$sourceKey',
    'channel': 'trendyol',
    'table_id': null,
    'opened_at': created,
    'business_day': istanbulDay(DateTime.parse(created)),
    'status': status,
    'total_kurus': header['total_kurus'],
    'paid_kurus': 0,
    'due_kurus': 0,
    'cancelled': {'Cancelled', 'UnSupplied'}.contains(status),
    'table_released': false,
    'platform_collection': 'Unknown',
  });
  add('platform_order_records', {
    'record_id': record,
    'order_id': orderId,
    'platform': 'trendyol',
    'external_supplier_id': supplier,
    'external_store_id': store,
    'external_order_id': package,
    'order_total_kurus': header['total_kurus'],
    'status': status,
    'gross_kurus': null,
    'commission_kurus': null,
    'discount_kurus': null,
    'net_kurus': null,
    'current_version_id': version,
  });
  add('platform_order_versions', {
    'record_id': record,
    'platform_version_id': version,
    ...header,
    'content_sha256': hash.sha256.convert(utf8.encode(definition)).toString(),
  });
  final repeats = <String, int>{};
  for (final line in lines) {
    final identity = Map<String, Object?>.from(line)..remove('ordinal');
    final key = canonicalJson(identity),
        occurrence = repeats.update(key, (n) => n + 1, ifAbsent: () => 0);
    add('platform_line_versions', {
      'platform_version_id': version,
      'line_version_id': ids.id('tgo_line_fact', [version, key, occurrence]),
      ...line,
    });
  }
  return {
    'source_updated_at': _stamp(stamp),
    'source_key': sourceKey,
    'order_id': orderId,
    'record_id': record,
    'platform_version_id': version,
    'line_count': lines.length,
    'rows': rows,
  };
}

/// The local writer keeps the last 200 operator outcomes in order.
/// Preserve the full bounded history, including identical repeated outcomes.
const tgoAuditSourceKey = 'audit:tgo';

Map<String, Object?> serializeTgoAudit(Object? source, String stamp) {
  if (source is! List || source.length > 200) {
    throw const FormatException('Invalid platform audit history');
  }
  String identifier(Object? value) {
    if (value is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{0,100}$').hasMatch(value)) {
      throw const FormatException('Invalid platform audit identity');
    }
    return value;
  }
  String utc(Object? value) {
    final s = _stamp(value);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?Z$').hasMatch(s)) {
      throw const FormatException('Invalid platform audit timestamp');
    }
    return s;
  }
  final entries = <Map<String, Object?>>[];
  const keys = {'platform', 'packageId', 'orderNumber', 'action', 'result', 'at'};
  for (final row in source) {
    if (row is! Map || row.length != keys.length ||
        !keys.every(row.containsKey) || row['platform'] != 'Trendyol Go' ||
        !const {'accept', 'ready', 'cancel'}.contains(row['action']) ||
        !const {'HATA', 'DOĞRULANDI', 'DOĞRULAMA BEKLENİYOR'}.contains(row['result'])) {
      throw const FormatException('Invalid platform audit outcome');
    }
    final package = identifier(row['packageId']);
    final order = identifier(row['orderNumber']);
    if (package.isEmpty && order.isEmpty) {
      throw const FormatException('Missing platform audit identity');
    }
    entries.add({
      'package_id': package, 'order_number': order,
      'action': row['action'], 'result': row['result'],
      'occurred_at': utc(row['at']),
    });
  }
  return {'source_updated_at': utc(stamp), 'audit_entries': entries};
}

/// Owner 2026-12-21: Yemeksepeti / Migros Yemek partner-panel day reports
/// (CSV import) as one full set. Trendyol Go declarations stay local: its
/// orders already come from the API. Only commercial facts: order id,
/// Istanbul time, gross, platform net, delivered/cancelled.
const platformReportsSourceKey = 'reports:core';
const _reportPlatforms = {'Yemeksepeti': 'yemeksepeti', 'Migros Yemek': 'migros'};

Map<String, Object?> serializePlatformReports(Object? source, String stamp) {
  if (source != null && source is! List) {
    throw const FormatException('Invalid platform report set');
  }
  int? nullableInt(Object? v) => v == null ? null : _int(v);
  final days = <Map<String, Object?>>[];
  for (final row in (source as List?) ?? const []) {
    if (row is! Map) throw const FormatException('Invalid platform report day');
    final platform = _reportPlatforms[row['source']];
    if (platform == null) continue;
    final day = _text(row['day'], required: true);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) {
      throw const FormatException('Invalid platform report day');
    }
    final orders = <Map<String, Object?>>[];
    final imported = row['importedOrders'];
    if (imported != null && imported is! List) {
      throw const FormatException('Invalid platform report orders');
    }
    for (final o in (imported as List?) ?? const []) {
      if (o is! Map) throw const FormatException('Invalid platform report order');
      final time = _text(o['time'], required: true);
      final status = _text(o['status'], required: true);
      if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time) ||
          !const {'delivered', 'cancelled'}.contains(status)) {
        throw const FormatException('Invalid platform report order');
      }
      orders.add({
        'id': _text(o['id'], required: true),
        'opened_at': '${day}T$time:00+03:00',
        'gross_kurus': _int(o['grossCents']),
        'net_kurus': nullableInt(o['netCents']),
        'status': status,
      });
    }
    days.add({
      'platform': platform,
      'day': day,
      'gross_kurus': _int(row['grossCents']),
      'order_count': nullableInt(row['orderCount']),
      'reported_net_kurus': nullableInt(row['reportedNetCents']),
      'voided': row['voided'] == true,
      'updated_at': _stamp(row['updatedAt']),
      'orders': orders,
    });
  }
  return {'source_updated_at': _stamp(stamp), 'days': days};
}

class TypedPlatformTransport implements SyncTransport {
  const TypedPlatformTransport(this.identities, this.delegate);
  final CloudIdentityMap identities;
  final SyncTransport delegate;
  SyncTransaction encode(SyncTransaction tx) => SyncTransaction(
    authorityEpoch: tx.authorityEpoch,
    sourceRevision: tx.sourceRevision,
    events: [for (final event in tx.events) _event(tx, event)],
  );
  SyncEvent _event(SyncTransaction tx, SyncEvent event) {
    final audit = event.entityType == 'tgoOperationAudit';
    final reports = event.entityType == 'manualDailyPlatformSales';
    if (!audit && !reports && event.entityType != 'trendyolGoOrders') return event;
    if (event.createdAt == null || (event.op != 'upsert' && !reports))
      throw const FormatException('Platform history cannot be erased');
    final source = event.op == 'upsert' ? jsonDecode(event.payloadJson) : null;
    final Map<String, Object?> payload;
    final String entityId;
    if (reports) {
      if (event.entityId != 'core') {
        throw const FormatException('Platform report source identity mismatch');
      }
      // A removed key is an empty set: the cloud drops what it held.
      payload = serializePlatformReports(source, event.createdAt!);
      entityId = platformReportsSourceKey;
    } else if (audit) {
      if (event.entityId != 'core') {
        throw const FormatException('Platform audit source identity mismatch');
      }
      payload = serializeTgoAudit(source, event.createdAt!);
      entityId = tgoAuditSourceKey;
    } else {
      if (source is! Map) {
        throw const FormatException('Invalid platform projection');
      }
      payload = serializeTgoOrder(
        Map<String, dynamic>.from(source), identities, event.createdAt!,
      );
      if (payload['source_key'] != event.entityId) {
        throw const FormatException('Platform source identity mismatch');
      }
      entityId = event.entityId;
    }
    final body = canonicalJson(payload);
    return SyncEvent(
      seq: event.seq,
      eventId:
          '${tx.authorityEpoch}:${tx.sourceRevision}:typed_platform:$entityId',
      entityType: 'typed_platform',
      entityId: entityId,
      op: 'upsert',
      payloadJson: body,
      payloadSha256: hash.sha256.convert(utf8.encode(body)).toString(),
      ordinal: event.ordinal,
      createdAt: event.createdAt,
    );
  }

  @override
  Future<IngestResult> ingest(SyncTransaction tx) {
    try {
      return delegate.ingest(encode(tx));
    } on FormatException {
      throw const SyncRejectedException('invalid_platform_projection');
    }
  }
}
