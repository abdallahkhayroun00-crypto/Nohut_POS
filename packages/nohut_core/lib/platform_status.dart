/// Platform Yönetimi read model (agreed on #51, 7236337904 / 7236393410),
/// shared by Windows, Android and the LAN/PWA clients so every surface —
/// the standalone page and the Ana Sayfa quick widget — derives the same
/// label and the same enabled/disabled decision from the same card.
///
/// Honesty rules: a provider without a verified, fresh readback is
/// `Bilinmiyor`; an unconnected provider is `Entegrasyon bekleniyor`; a
/// pending or uncertain command blocks further toggles until reconciled.
/// Nothing here mutates anything.
library;

const platformProviderOrder = ['trendyol_go', 'yemeksepeti', 'migros_yemek'];

const platformDisplayNames = {
  'trendyol_go': 'Trendyol GO',
  'yemeksepeti': 'Yemeksepeti',
  'migros_yemek': 'Migros Yemek',
};

/// A readback older than this is shown as unknown and cannot be toggled.
const platformStatusFreshFor = Duration(minutes: 10);

enum PlatformConnection { connected, notConnected, disabled }

enum PlatformWorking { open, closed, unknown }

class PlatformPending {
  const PlatformPending(this.requestId, this.target, this.outcome);
  final String requestId;
  final PlatformWorking target;

  /// `pending` (sent, waiting) or `unknown` (lost answer; reconcile only).
  final String outcome;
}

class PlatformAuditEntry {
  const PlatformAuditEntry({required this.at, required this.actor, required this.action,
      this.oldStatus, this.newStatus, required this.outcome, this.subject});
  final String at, actor, action, outcome;
  final String? oldStatus, newStatus;

  /// What the action touched (product or category name); null for the store.
  final String? subject;

  Map<String, Object?> toJson() => {'at': at, 'actor': actor, 'action': action,
    'oldStatus': oldStatus, 'newStatus': newStatus, 'outcome': outcome,
    if (subject != null) 'subject': subject};

  static PlatformAuditEntry fromJson(Map a) => PlatformAuditEntry(at: '${a['at']}',
      actor: '${a['actor'] ?? ''}', action: '${a['action']}', oldStatus: a['oldStatus'] as String?,
      newStatus: a['newStatus'] as String?, outcome: '${a['outcome']}',
      subject: a['subject'] is String ? a['subject'] as String : null);
}

/// One product of a platform menu, as the platform reported it.
class PlatformMenuProduct {
  const PlatformMenuProduct({required this.id, required this.name, required this.active,
      this.priceCents, this.sectionId});
  final String id, name;
  final bool active;
  final int? priceCents;
  final String? sectionId;

  PlatformMenuProduct withActive(bool v) => PlatformMenuProduct(id: id, name: name,
      active: v, priceCents: priceCents, sectionId: sectionId);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'active': active,
    'priceCents': priceCents, 'sectionId': sectionId};
}

/// One category (Trendyol: section) with its products in platform order.
class PlatformMenuSection {
  const PlatformMenuSection({required this.id, required this.name, required this.active,
      this.products = const []});
  final String id, name;
  final bool active;
  final List<PlatformMenuProduct> products;

  /// Products without a category are grouped under this pseudo id; it has
  /// no platform switch of its own.
  static const looseId = '_';
  bool get isLoose => id == looseId;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'active': active,
    'products': [for (final p in products) p.toJson()]};
}

/// The platform's own menu (what customers see there). Read-only snapshot;
/// switching an item is a separate confirmed command.
class PlatformCatalog {
  const PlatformCatalog(this.sections, {required this.readAt});
  final List<PlatformMenuSection> sections;
  final DateTime readAt;

  Iterable<PlatformMenuProduct> get products => sections.expand((s) => s.products);
  int get productCount => products.length;
  int get activeProducts => products.where((p) => p.active).length;
  int get activeSections => sections.where((s) => !s.isLoose && s.active).length;
  int get sectionCount => sections.where((s) => !s.isLoose).length;

  PlatformMenuProduct? product(String id) => products.where((p) => p.id == id).firstOrNull;
  PlatformMenuSection? section(String id) => sections.where((s) => s.id == id).firstOrNull;

  Map<String, Object?> toJson() => {'readAt': readAt.toUtc().toIso8601String(),
    'sections': [for (final s in sections) s.toJson()]};

  static bool _active(Object? v) => '$v'.toUpperCase() != 'PASSIVE' && '$v'.toUpperCase() != 'INACTIVE' && v != false;

  static int? _cents(Object? v) => v is num ? (v * 100).round() : null;

  /// Our own [toJson] shape (phones rebuild the Windows snapshot).
  static PlatformCatalog? fromJson(Object? json) {
    if (json is! Map || json['sections'] is! List) return null;
    final at = DateTime.tryParse('${json['readAt']}')?.toUtc();
    if (at == null) return null;
    return PlatformCatalog([
      for (final s in (json['sections'] as List).whereType<Map>())
        PlatformMenuSection(id: '${s['id']}', name: '${s['name']}', active: s['active'] != false, products: [
          for (final p in (s['products'] is List ? s['products'] as List : const []).whereType<Map>())
            PlatformMenuProduct(id: '${p['id']}', name: '${p['name']}', active: p['active'] != false,
                priceCents: p['priceCents'] is int ? p['priceCents'] as int : null,
                sectionId: p['sectionId'] as String?),
        ]),
    ], readAt: at);
  }

  /// Trendyol GO menu payload (`GET .../stores/{id}/products`). Tolerant:
  /// `sections[]` may list product ids or product objects, `products[]`
  /// carries the details. Returns null when nothing recognisable came back,
  /// so the page says "okunamadı" instead of showing an empty menu.
  static PlatformCatalog? parseTrendyol(Object? payload, {required DateTime readAt}) {
    if (payload is! Map) return null;
    final details = <String, Map>{};
    for (final p in (payload['products'] is List ? payload['products'] as List : const []).whereType<Map>()) {
      final id = '${p['id'] ?? ''}'.trim();
      if (id.isNotEmpty) details[id] = p;
    }
    String name(Map p) => '${p['name'] ?? p['title'] ?? ''}'.trim();
    PlatformMenuProduct product(String id, Map? p, String? section) => PlatformMenuProduct(
        id: id, name: p == null || name(p).isEmpty ? 'Ürün $id' : name(p),
        active: p == null ? true : _active(p['status']),
        priceCents: p == null ? null : _cents(p['sellingPrice'] ?? p['price'] ?? p['originalPrice']),
        sectionId: section);
    final sections = <PlatformMenuSection>[];
    final placed = <String>{};
    for (final s in (payload['sections'] is List ? payload['sections'] as List : const []).whereType<Map>()) {
      final sid = '${s['id'] ?? ''}'.trim();
      if (sid.isEmpty) continue;
      final items = <PlatformMenuProduct>[];
      for (final raw in (s['products'] is List ? s['products'] as List : const [])) {
        final id = '${raw is Map ? raw['id'] ?? raw['productId'] ?? '' : raw}'.trim();
        if (id.isEmpty || placed.contains(id)) continue;
        placed.add(id);
        final p = details[id] ?? (raw is Map && raw['name'] != null ? raw : null);
        items.add(product(id, p, sid));
      }
      sections.add(PlatformMenuSection(id: sid, name: name(s).isEmpty ? 'Kategori $sid' : name(s),
          active: _active(s['status']), products: items));
    }
    final loose = [for (final e in details.entries) if (!placed.contains(e.key)) product(e.key, e.value, null)];
    if (loose.isNotEmpty) {
      sections.add(PlatformMenuSection(id: PlatformMenuSection.looseId, name: 'Kategorisiz', active: true, products: loose));
    }
    if (sections.isEmpty) return null;
    return PlatformCatalog(sections, readAt: readAt);
  }
}

class PlatformHours {
  const PlatformHours(this.dayOfWeek, this.opening, this.closing);
  final String dayOfWeek, opening, closing;
}

class PlatformCard {
  const PlatformCard({
    required this.provider,
    required this.connection,
    this.working = PlatformWorking.unknown,
    this.verifiedStoreId,
    this.verifiedStoreName,
    this.lastVerifiedAt,
    this.scheduleState = 'unknown',
    this.workingHours = const [],
    this.pending,
    this.audit = const [],
    this.canToggleStore = false,
    this.canEditHours = false,
    this.canToggleCatalog = false,
    this.note,
    this.menu,
    this.menuNote,
  });

  final String provider;
  final PlatformConnection connection;
  final PlatformWorking working;
  final String? verifiedStoreId, verifiedStoreName, note;
  final DateTime? lastVerifiedAt;
  final String scheduleState;
  final List<PlatformHours> workingHours;
  final PlatformPending? pending;
  final List<PlatformAuditEntry> audit;

  /// The platform's own menu when it was read (Windows reads it on demand).
  final PlatformCatalog? menu;

  /// Why the menu is missing or could not be read.
  final String? menuNote;

  /// Provider capabilities (what the integration supports), not grants.
  final bool canToggleStore, canEditHours, canToggleCatalog;

  String get displayName => platformDisplayNames[provider] ?? provider;

  bool isStale(DateTime now) =>
      lastVerifiedAt == null || now.difference(lastVerifiedAt!) > platformStatusFreshFor;

  /// The status every surface shows.
  String statusLabel(DateTime now) {
    if (connection != PlatformConnection.connected) return 'Entegrasyon bekleniyor';
    if (pending != null) return pending!.outcome == 'unknown' ? 'Doğrulanıyor' : 'İşleniyor';
    if (working == PlatformWorking.unknown || isStale(now)) return 'Bilinmiyor';
    return working == PlatformWorking.open ? 'Açık' : 'Kapalı';
  }

  /// The one action offered: close an open store, open a closed one.
  PlatformWorking? get toggleTarget => switch (working) {
    PlatformWorking.open => PlatformWorking.closed,
    PlatformWorking.closed => PlatformWorking.open,
    PlatformWorking.unknown => null,
  };

  /// Null when the toggle may be offered; otherwise the reason shown.
  String? toggleBlockedReason(DateTime now, {required bool granted}) {
    if (!granted) return 'Bu işlem için yetkiniz yok.';
    if (connection != PlatformConnection.connected) {
      return note ?? 'Bu platformun resmî entegrasyonu henüz bağlı değil.';
    }
    if (!canToggleStore) return note ?? 'Bu platformda Aç/Kapat henüz desteklenmiyor.';
    if (pending != null) return 'Önceki istek doğrulanıyor.';
    if (working == PlatformWorking.unknown || isStale(now)) {
      return 'Güncel durum doğrulanmadı. Önce Yenile.';
    }
    return null;
  }

  static PlatformWorking _working(Object? v) => switch (v) {
    'OPEN' => PlatformWorking.open,
    'CLOSED' => PlatformWorking.closed,
    _ => PlatformWorking.unknown,
  };

  static String workingWire(PlatformWorking w) => switch (w) {
    PlatformWorking.open => 'OPEN',
    PlatformWorking.closed => 'CLOSED',
    PlatformWorking.unknown => 'UNKNOWN',
  };

  /// From the backend read model; unknown shapes degrade to "unknown".
  factory PlatformCard.fromJson(Map json) {
    final caps = json['capabilities'] is Map ? json['capabilities'] as Map : const {};
    final pending = json['pendingMutation'] is Map ? json['pendingMutation'] as Map : null;
    return PlatformCard(
      provider: '${json['provider']}',
      connection: switch (json['connectionState']) {
        'connected' => PlatformConnection.connected,
        'disabled' => PlatformConnection.disabled,
        _ => PlatformConnection.notConnected,
      },
      working: _working(json['workingStatus']),
      verifiedStoreId: json['verifiedStoreId'] as String?,
      verifiedStoreName: json['verifiedStoreName'] as String?,
      lastVerifiedAt: DateTime.tryParse('${json['lastVerifiedAt'] ?? ''}')?.toUtc(),
      scheduleState: '${json['scheduleState'] ?? 'unknown'}',
      workingHours: [
        for (final h in (json['workingHours'] is List ? json['workingHours'] as List : const []))
          if (h is Map) PlatformHours('${h['dayOfWeek']}', '${h['openingTime'] ?? h['opening']}',
              '${h['closingTime'] ?? h['closing']}'),
      ],
      pending: pending == null ? null : PlatformPending('${pending['requestId']}',
          _working(pending['targetStatus']), '${pending['outcome']}'),
      audit: [
        for (final a in (json['auditHistory'] is List ? json['auditHistory'] as List : const []))
          if (a is Map) PlatformAuditEntry.fromJson(a),
      ],
      canToggleStore: caps['toggleStore'] == true,
      canEditHours: caps['editHours'] == true,
      canToggleCatalog: caps['toggleCatalog'] == true,
      note: json['note'] as String?,
      menu: PlatformCatalog.fromJson(json['menu']),
      menuNote: json['menuNote'] as String?,
    );
  }

  /// Hours edits need a verified store and the platform write path.
  String? hoursBlockedReason(DateTime now, {required bool granted}) {
    if (!granted) return 'Bu işlem için yetkiniz yok.';
    if (connection != PlatformConnection.connected) return note ?? 'Entegrasyon bağlı değil.';
    if (!canEditHours) return 'Çalışma saati düzenleme bu bilgisayarda kapalı.';
    if (verifiedStoreId == null || isStale(now)) return 'Önce Yenile ile mağazayı doğrulayın.';
    return null;
  }

  /// Product/category switches need a fresh menu read and the write path.
  String? catalogBlockedReason({required bool granted}) {
    if (!granted) return 'Bu işlem için yetkiniz yok.';
    if (connection != PlatformConnection.connected) return note ?? 'Entegrasyon bağlı değil.';
    if (!canToggleCatalog) return 'Ürün açma/kapatma bu bilgisayarda kapalı.';
    if (menu == null) return menuNote ?? 'Önce menüyü platformdan okuyun.';
    return null;
  }

  static String _connectionWire(PlatformConnection c) => switch (c) {
    PlatformConnection.connected => 'connected',
    PlatformConnection.disabled => 'disabled',
    PlatformConnection.notConnected => 'not_connected',
  };

  /// The same shape [fromJson] reads, so Windows can serve its cards to the
  /// LAN/phone clients and they rebuild the identical card.
  Map<String, Object?> toJson() => {
    'provider': provider,
    'connectionState': _connectionWire(connection),
    'workingStatus': workingWire(working),
    'verifiedStoreId': verifiedStoreId,
    'verifiedStoreName': verifiedStoreName,
    'lastVerifiedAt': lastVerifiedAt?.toUtc().toIso8601String(),
    'scheduleState': scheduleState,
    'workingHours': [
      for (final h in workingHours)
        {'dayOfWeek': h.dayOfWeek, 'openingTime': h.opening, 'closingTime': h.closing},
    ],
    'pendingMutation': pending == null ? null : {
      'requestId': pending!.requestId,
      'targetStatus': workingWire(pending!.target),
      'outcome': pending!.outcome,
    },
    'auditHistory': [for (final a in audit) a.toJson()],
    'capabilities': {
      'toggleStore': canToggleStore, 'editHours': canEditHours, 'toggleCatalog': canToggleCatalog,
    },
    'note': note,
    if (menu != null) 'menu': menu!.toJson(),
    if (menuNote != null) 'menuNote': menuNote,
  };

  PlatformCard copyWith({PlatformCatalog? menu, String? menuNote, List<PlatformAuditEntry>? audit,
      bool? canEditHours, bool? canToggleCatalog}) => PlatformCard(
    provider: provider, connection: connection, working: working, verifiedStoreId: verifiedStoreId,
    verifiedStoreName: verifiedStoreName, lastVerifiedAt: lastVerifiedAt, scheduleState: scheduleState,
    workingHours: workingHours, pending: pending, audit: audit ?? this.audit, canToggleStore: canToggleStore,
    canEditHours: canEditHours ?? this.canEditHours, canToggleCatalog: canToggleCatalog ?? this.canToggleCatalog,
    note: note, menu: menu ?? this.menu, menuNote: menuNote ?? this.menuNote);

  /// Always three cards in the fixed order; missing providers are shown
  /// as not connected rather than hidden.
  static List<PlatformCard> completeSet(Iterable<PlatformCard> known) {
    final byId = {for (final c in known) c.provider: c};
    return [
      for (final id in platformProviderOrder)
        byId[id] ?? PlatformCard(provider: id, connection: PlatformConnection.notConnected),
    ];
  }
}

const _days = {
  'MONDAY': 'Pazartesi', 'TUESDAY': 'Salı', 'WEDNESDAY': 'Çarşamba', 'THURSDAY': 'Perşembe',
  'FRIDAY': 'Cuma', 'SATURDAY': 'Cumartesi', 'SUNDAY': 'Pazar',
};

String platformDayName(String wire) => _days[wire.toUpperCase()] ?? wire;

/// Audit wording shared by every surface.
String platformStatusWord(String? s) => switch (s) { 'OPEN' => 'Açık', 'CLOSED' => 'Kapalı', _ => '?' };

String platformOutcomeWord(String s) => switch (s) {
  'confirmed' => 'doğrulandı', 'unknown' => 'belirsiz, doğrulanıyor', 'failed' => 'başarısız',
  'rejected' => 'reddedildi', 'pending' => 'bekliyor', _ => s,
};

String platformVerifiedText(DateTime? t) {
  if (t == null) return 'Hiç doğrulanmadı';
  final l = t.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return 'Son doğrulama ${two(l.day)}.${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
}

const platformWeekdays = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'];

/// `11:00:00` → `11:00`.
String platformClock(String t) => RegExp(r'^\d{2}:\d{2}').firstMatch(t)?.group(0) ?? t;

String platformStamp(String iso) {
  final t = DateTime.tryParse(iso);
  if (t == null) return iso;
  final l = t.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(l.day)}.${two(l.month)} ${two(l.hour)}:${two(l.minute)}';
}

/// One line per audit entry, the same on every surface.
String platformAuditText(PlatformAuditEntry a) {
  final what = switch (a.action) {
    'store_status' => 'Restoran ${platformStatusWord(a.oldStatus)} › ${platformStatusWord(a.newStatus)}',
    'product_status' => 'Ürün ${a.subject ?? ''}: ${a.newStatus == 'ACTIVE' ? 'satışa açıldı' : 'satışa kapatıldı'}',
    'section_status' => 'Kategori ${a.subject ?? ''}: ${a.newStatus == 'ACTIVE' ? 'açıldı' : 'kapatıldı'}',
    'working_hours' => 'Çalışma saatleri güncellendi',
    _ => a.action,
  };
  return '$what · ${platformOutcomeWord(a.outcome)}';
}
