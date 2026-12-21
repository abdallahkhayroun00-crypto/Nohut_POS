/// Platform Yönetimi data path on Windows. One [PlatformControl] feeds both
/// the standalone page and the Ana Sayfa quick widget, so they can never
/// disagree. Until the backend provider path (#50: verified store readback,
/// durable idempotent `platform_store_status_set`, readback reconciliation)
/// is connected, [PendingPlatformControl] reports the truth: Trendyol GO
/// credentials may be present, but no verified store status exists, so
/// every toggle is disabled with the reason shown. No provider is called.
library;

import 'dart:convert';
import 'dart:io';

import 'package:nohut_core/platform_status.dart';

import 'tgo_review_api.dart';
import 'trendyol_admin.dart';
import 'trendyol_go_readonly.dart';

abstract class PlatformControl {
  Future<List<PlatformCard>> load();

  /// Read-only verification (provider readback).
  Future<void> refresh(String provider);

  /// One durable, idempotent command; the result is reconciled by readback
  /// and the next [load] shows the verified outcome. Never retried blindly.
  Future<void> setStoreStatus(String provider, PlatformWorking target,
      {required PlatformWorking expected});

  /// Read-only: reads the platform's own menu; the next [load] carries it.
  Future<void> refreshMenu(String provider) async =>
      throw const PlatformUnavailable('Bu platformun menüsü okunamıyor.');

  /// One product on/off on the platform menu (not the POS or QR menu).
  /// Refused unless the live state still equals [expected].
  Future<void> setProductActive(String provider, String productId, bool active,
          {required bool expected}) async =>
      throw const PlatformUnavailable('Ürün açma/kapatma bu platformda yok.');

  /// One category on/off on the platform menu.
  Future<void> setSectionActive(String provider, String sectionId, bool active,
          {required bool expected}) async =>
      throw const PlatformUnavailable('Kategori açma/kapatma bu platformda yok.');

  /// Replaces the weekly hours on the platform; a day missing is closed.
  Future<void> setWorkingHours(String provider, List<PlatformHours> hours) async =>
      throw const PlatformUnavailable('Çalışma saati düzenleme bu platformda yok.');
}

class PlatformUnavailable implements Exception {
  const PlatformUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

class PendingPlatformControl extends PlatformControl {
  PendingPlatformControl({this.tgo});
  final TrendyolGoReadonly? tgo;

  static const waitingNote =
      'Mağaza durumu bulut üzerinden doğrulanacak. Platform bağlantısı hazırlanıyor.';

  @override
  Future<List<PlatformCard>> load() async {
    final tgoReady = tgo?.credentials?.valid == true;
    return PlatformCard.completeSet([
      PlatformCard(
        provider: 'trendyol_go',
        connection: tgoReady ? PlatformConnection.connected : PlatformConnection.notConnected,
        verifiedStoreId: null,
        note: tgoReady ? waitingNote : 'Trendyol GO API bilgileri bu bilgisayarda kayıtlı değil.',
      ),
      const PlatformCard(provider: 'yemeksepeti', connection: PlatformConnection.notConnected,
          note: 'Yemeksepeti için doğrulanmış resmî entegrasyon yok.'),
      const PlatformCard(provider: 'migros_yemek', connection: PlatformConnection.notConnected,
          note: 'Migros Yemek için yetkili entegrasyon yok.'),
    ]);
  }

  @override
  Future<void> refresh(String provider) async {}

  @override
  Future<void> setStoreStatus(String provider, PlatformWorking target,
      {required PlatformWorking expected}) async =>
      throw const PlatformUnavailable(waitingNote);
}

/// Resolves the real control on first use, so servers built before the
/// Trendyol client exists share the same instance as the Windows page.
class DeferredPlatformControl extends PlatformControl {
  DeferredPlatformControl(this._resolve);
  final PlatformControl Function() _resolve;
  @override
  Future<List<PlatformCard>> load() => _resolve().load();
  @override
  Future<void> refresh(String provider) => _resolve().refresh(provider);
  @override
  Future<void> setStoreStatus(String provider, PlatformWorking target,
          {required PlatformWorking expected}) =>
      _resolve().setStoreStatus(provider, target, expected: expected);
  @override
  Future<void> refreshMenu(String provider) => _resolve().refreshMenu(provider);
  @override
  Future<void> setProductActive(String provider, String productId, bool active,
          {required bool expected}) =>
      _resolve().setProductActive(provider, productId, active, expected: expected);
  @override
  Future<void> setSectionActive(String provider, String sectionId, bool active,
          {required bool expected}) =>
      _resolve().setSectionActive(provider, sectionId, active, expected: expected);
  @override
  Future<void> setWorkingHours(String provider, List<PlatformHours> hours) =>
      _resolve().setWorkingHours(provider, hours);
}

/// Windows-local Trendyol GO control until the cloud provider path (#50)
/// is verified. Uses the PC's own credentials and only the documented
/// endpoints:
///  * `GET .../stores` (read-back: `workingStatus`, `workingHours`);
///  * `GET .../stores/{id}/products` (platform menu read-back);
///  * `PUT .../stores/{id}/status` (OPEN/CLOSED);
///  * `PUT .../stores/{id}/working-hours`;
///  * `PUT .../stores/{id}/products/{p}/status`, `.../sections/{s}/status`.
/// Rules:
///  * `load` never calls the provider (the Ana Sayfa widget polls it);
///  * a command first reads back and refuses unless the live state still
///    equals what the operator saw (`expected`);
///  * exactly one restaurant must be returned for the supplier, otherwise
///    nothing is changed (no guessing which branch);
///  * after a write the state is read back; only that readback is shown.
///    Nothing is retried;
///  * every write lands in the İşlem Geçmişi, kept on disk ([auditFile]).
/// Yemeksepeti and Migros Yemek stay on [PendingPlatformControl].
class LocalTrendyolPlatformControl extends PlatformControl {
  LocalTrendyolPlatformControl({
    required this.fallback,
    required this.api,
    required this.admin,
    this.auditFile,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final PlatformControl fallback;
  final TgoReviewApi? Function() api;
  final TgoMealAdmin? Function() admin;

  /// Where the history survives a restart; null keeps it in memory.
  final File? Function()? auditFile;
  final DateTime Function() _now;

  PlatformWorking _working = PlatformWorking.unknown;
  String? _storeId, _storeName, _note, _menuNote;
  DateTime? _verifiedAt;
  List<PlatformHours> _hours = const [];
  PlatformCatalog? _menu;
  List<PlatformAuditEntry>? _audit;
  bool _operationInFlight = false;

  static const _tgo = 'trendyol_go';
  static const auditKeep = 50;

  List<PlatformAuditEntry> get _history {
    if (_audit != null) return _audit!;
    final list = <PlatformAuditEntry>[];
    try {
      final f = auditFile?.call();
      if (f != null && f.existsSync()) {
        final raw = jsonDecode(f.readAsStringSync());
        if (raw is List) list.addAll([for (final a in raw.whereType<Map>()) PlatformAuditEntry.fromJson(a)]);
      }
    } catch (_) {
      // A damaged history file never blocks the page; it starts again.
    }
    return _audit = list;
  }

  void _record(PlatformAuditEntry e) {
    final list = _history..add(e);
    if (list.length > auditKeep) list.removeRange(0, list.length - auditKeep);
    try {
      final f = auditFile?.call();
      if (f != null) {
        f.parent.createSync(recursive: true);
        final tmp = File('${f.path}.tmp')..writeAsStringSync(jsonEncode([for (final a in list) a.toJson()]), flush: true);
        tmp.renameSync(f.path);
      }
    } catch (_) {
      // Kept in memory; the on-screen history still shows it.
    }
  }

  PlatformAuditEntry _entry(String action, String outcome, {String? from, String? to, String? subject}) =>
      PlatformAuditEntry(at: _now().toUtc().toIso8601String(), actor: 'Windows POS', action: action,
          oldStatus: from, newStatus: to, outcome: outcome, subject: subject);

  @override
  Future<List<PlatformCard>> load() async {
    final base = await fallback.load();
    final reader = api();
    if (reader == null) return base;
    final canWrite = admin() != null;
    final card = PlatformCard(
      provider: _tgo,
      connection: PlatformConnection.connected,
      working: _working,
      verifiedStoreId: _storeId,
      verifiedStoreName: _storeName,
      lastVerifiedAt: _verifiedAt,
      workingHours: _hours,
      audit: List.unmodifiable(_history.reversed.take(20)),
      canToggleStore: canWrite,
      canEditHours: canWrite,
      canToggleCatalog: canWrite,
      menu: _menu,
      menuNote: _menuNote,
      note: _note ?? (_verifiedAt == null
          ? 'Durum otomatik doğrulanır; isterseniz Yenile\'ye basın.' : null),
    );
    return [for (final c in base) c.provider == _tgo ? card : c];
  }

  Future<TgoStore?> _read() async {
    final reader = api();
    if (reader == null) {
      _working = PlatformWorking.unknown;
      throw const PlatformUnavailable('Trendyol GO API bilgileri bu bilgisayarda kayıtlı değil.');
    }
    final res = await reader.stores();
    if (!res.ok) {
      _working = PlatformWorking.unknown;
      _note = 'Trendyol GO durumu okunamadı. Otomatik yeniden denenecek.';
      throw PlatformUnavailable(_note!);
    }
    if (res.stores.length != 1) {
      _note = res.stores.isEmpty
          ? 'Trendyol GO hesabında restoran bulunamadı.'
          : 'Hesapta birden fazla restoran var; hangisinin değişeceği doğrulanamadığı için işlemler kapalı.';
      _working = PlatformWorking.unknown;
      _storeId = null;
      _storeName = null;
      _hours = const [];
      return null;
    }
    final store = res.stores.single;
    _note = null;
    _storeId = store.id;
    _storeName = store.name;
    _working = switch (store.workingStatus) {
      'OPEN' => PlatformWorking.open,
      'CLOSED' => PlatformWorking.closed,
      _ => PlatformWorking.unknown,
    };
    _hours = [
      for (final h in store.workingHours)
        if (platformWeekdays.contains(h['dayOfWeek']))
          PlatformHours(h['dayOfWeek']!, platformClock(h['openingTime'] ?? ''), platformClock(h['closingTime'] ?? '')),
    ];
    _verifiedAt = _now().toUtc();
    return store;
  }

  Future<PlatformCatalog?> _readMenu(String storeId) async {
    final reader = api();
    if (reader == null) return null;
    final res = await reader.menu(storeId);
    if (!res.ok) {
      _menuNote = 'Trendyol GO menüsü okunamadı (${res.failure!.outcome.name}). Biraz sonra tekrar deneyin.';
      throw PlatformUnavailable(_menuNote!);
    }
    final menu = PlatformCatalog.parseTrendyol(res.payload, readAt: _now().toUtc());
    if (menu == null) {
      _menuNote = 'Trendyol GO menüsü beklenen biçimde gelmedi; ürünler gösterilemiyor.';
      _menu = null;
      throw PlatformUnavailable(_menuNote!);
    }
    _menuNote = null;
    return _menu = menu;
  }

  Future<T> _exclusive<T>(Future<T> Function() run) async {
    if (_operationInFlight) {
      throw const PlatformUnavailable('Önceki işlem doğrulanıyor. Biraz sonra tekrar deneyin.');
    }
    _operationInFlight = true;
    try {
      return await run();
    } finally {
      _operationInFlight = false;
    }
  }

  TgoMealAdmin _writer() => admin() ??
      (throw const PlatformUnavailable('Trendyol GO API bilgileri bu bilgisayarda kayıtlı değil.'));

  Future<int> _verifiedStore() async {
    final store = await _read();
    if (store == null || _storeId == null) throw PlatformUnavailable(_note ?? 'Mağaza doğrulanamadı.');
    final id = int.tryParse(store.id);
    if (id == null) throw const PlatformUnavailable('Restoran kimliği geçersiz.');
    return id;
  }

  @override
  Future<void> refresh(String provider) async {
    if (provider != _tgo) return fallback.refresh(provider);
    if (_operationInFlight || api() == null) return;
    _operationInFlight = true;
    try {
      await _read();
    } finally {
      _operationInFlight = false;
    }
  }

  @override
  Future<void> refreshMenu(String provider) async {
    if (provider != _tgo) return fallback.refreshMenu(provider);
    if (api() == null) throw const PlatformUnavailable('Trendyol GO API bilgileri bu bilgisayarda kayıtlı değil.');
    await _exclusive(() async {
      final store = _storeId ?? (await _read())?.id;
      if (store == null) throw PlatformUnavailable(_note ?? 'Mağaza doğrulanamadı.');
      await _readMenu(store);
    });
  }

  @override
  Future<void> setStoreStatus(String provider, PlatformWorking target,
      {required PlatformWorking expected}) async {
    if (provider != _tgo) {
      return fallback.setStoreStatus(provider, target, expected: expected);
    }
    await _exclusive(() async {
      if (target == PlatformWorking.unknown || target == expected) {
        throw const PlatformUnavailable('Geçersiz Aç/Kapat isteği.');
      }
      final writer = _writer();
      final id = await _verifiedStore();
      if (_working == PlatformWorking.unknown) {
        throw PlatformUnavailable(_note ?? 'Güncel durum doğrulanamadı.');
      }
      if (_working != expected) {
        throw const PlatformUnavailable('Restoran durumu bu arada değişti. Yenileyip tekrar deneyin.');
      }
      final from = PlatformCard.workingWire(_working);
      final to = PlatformCard.workingWire(target);
      try {
        await writer.updateStoreStatus(storeId: id, open: target == PlatformWorking.open);
      } on FormatException catch (e) {
        _record(_entry('store_status', 'failed', from: from, to: to));
        throw PlatformUnavailable(e.message);
      }
      await _read();
      final outcome = _working == target ? 'confirmed' : 'unconfirmed';
      _record(_entry('store_status', outcome, from: from, to: to));
      if (outcome != 'confirmed') {
        throw const PlatformUnavailable(
            'Platform isteği kabul etti ama durum henüz doğrulanamadı. Biraz sonra Yenile\'ye basın.');
      }
    });
  }

  String _wire(bool active) => active ? 'ACTIVE' : 'PASSIVE';

  @override
  Future<void> setProductActive(String provider, String productId, bool active,
      {required bool expected}) async {
    if (provider != _tgo) return fallback.setProductActive(provider, productId, active, expected: expected);
    await _exclusive(() async {
      if (active == expected) throw const PlatformUnavailable('Geçersiz ürün isteği.');
      final writer = _writer();
      final id = await _verifiedStore();
      final pid = int.tryParse(productId);
      if (pid == null) throw const PlatformUnavailable('Ürün kimliği geçersiz.');
      final live = (await _readMenu(_storeId!))?.product(productId);
      if (live == null) throw const PlatformUnavailable('Ürün platform menüsünde bulunamadı.');
      if (live.active != expected) {
        throw const PlatformUnavailable('Ürün durumu bu arada değişti. Liste yenilendi; tekrar bakın.');
      }
      try {
        await writer.updateProductStatus(storeId: id, productId: pid, active: active);
      } on FormatException catch (e) {
        _record(_entry('product_status', 'failed', from: _wire(expected), to: _wire(active), subject: live.name));
        throw PlatformUnavailable(e.message);
      }
      var outcome = 'unconfirmed';
      try {
        outcome = (await _readMenu(_storeId!))?.product(productId)?.active == active ? 'confirmed' : 'unconfirmed';
      } on PlatformUnavailable {
        // The write was accepted; the readback decides later.
      }
      _record(_entry('product_status', outcome, from: _wire(expected), to: _wire(active), subject: live.name));
      if (outcome != 'confirmed') {
        throw const PlatformUnavailable('Platform isteği kabul etti; menü okununca doğrulanacak. Biraz sonra Menüyü Yenile.');
      }
    });
  }

  @override
  Future<void> setSectionActive(String provider, String sectionId, bool active,
      {required bool expected}) async {
    if (provider != _tgo) return fallback.setSectionActive(provider, sectionId, active, expected: expected);
    await _exclusive(() async {
      if (active == expected) throw const PlatformUnavailable('Geçersiz kategori isteği.');
      final writer = _writer();
      final id = await _verifiedStore();
      final sid = int.tryParse(sectionId);
      if (sid == null) throw const PlatformUnavailable('Kategori kimliği geçersiz.');
      final live = (await _readMenu(_storeId!))?.section(sectionId);
      if (live == null || live.isLoose) throw const PlatformUnavailable('Kategori platform menüsünde bulunamadı.');
      if (live.active != expected) {
        throw const PlatformUnavailable('Kategori durumu bu arada değişti. Liste yenilendi; tekrar bakın.');
      }
      try {
        await writer.updateSectionStatus(storeId: id, sectionId: sid, active: active);
      } on FormatException catch (e) {
        _record(_entry('section_status', 'failed', from: _wire(expected), to: _wire(active), subject: live.name));
        throw PlatformUnavailable(e.message);
      }
      var outcome = 'unconfirmed';
      try {
        outcome = (await _readMenu(_storeId!))?.section(sectionId)?.active == active ? 'confirmed' : 'unconfirmed';
      } on PlatformUnavailable {
        // Decided by the next readback.
      }
      _record(_entry('section_status', outcome, from: _wire(expected), to: _wire(active), subject: live.name));
      if (outcome != 'confirmed') {
        throw const PlatformUnavailable('Platform isteği kabul etti; menü okununca doğrulanacak. Biraz sonra Menüyü Yenile.');
      }
    });
  }

  static String _key(Iterable<PlatformHours> hours) =>
      ([for (final h in hours) '${h.dayOfWeek} ${platformClock(h.opening)}-${platformClock(h.closing)}']..sort()).join('|');

  @override
  Future<void> setWorkingHours(String provider, List<PlatformHours> hours) async {
    if (provider != _tgo) return fallback.setWorkingHours(provider, hours);
    await _exclusive(() async {
      final clock = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
      if (hours.isEmpty) {
        throw const PlatformUnavailable('En az bir gün açık olmalı. Tamamen kapatmak için Kapat düğmesini kullanın.');
      }
      for (final h in hours) {
        if (!platformWeekdays.contains(h.dayOfWeek) || !clock.hasMatch(h.opening) ||
            !clock.hasMatch(h.closing) || h.opening == h.closing) {
          throw PlatformUnavailable('${platformDayName(h.dayOfWeek)}: saat geçersiz.');
        }
      }
      final writer = _writer();
      final id = await _verifiedStore();
      final before = _key(_hours);
      try {
        await writer.updateWorkingHours(storeId: id, hours: [
          for (final h in hours)
            {'dayOfWeek': h.dayOfWeek, 'openingTime': '${h.opening}:00', 'closingTime': '${h.closing}:00'},
        ]);
      } on FormatException catch (e) {
        _record(_entry('working_hours', 'failed', from: before, to: _key(hours)));
        throw PlatformUnavailable(e.message);
      }
      await _read();
      final outcome = _key(_hours) == _key(hours) ? 'confirmed' : 'unconfirmed';
      _record(_entry('working_hours', outcome, from: before, to: _key(hours)));
      if (outcome != 'confirmed') {
        throw const PlatformUnavailable('Platform isteği kabul etti ama saatler henüz okunamadı. Biraz sonra Yenile.');
      }
    });
  }
}
