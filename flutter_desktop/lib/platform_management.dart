/// Platform Yönetimi data path on Windows. One [PlatformControl] feeds both
/// the standalone page and the Ana Sayfa quick widget, so they can never
/// disagree. Until the backend provider path (#50: verified store readback,
/// durable idempotent `platform_store_status_set`, readback reconciliation)
/// is connected, [PendingPlatformControl] reports the truth: Trendyol GO
/// credentials may be present, but no verified store status exists, so
/// every toggle is disabled with the reason shown. No provider is called.
library;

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
}

class PlatformUnavailable implements Exception {
  const PlatformUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

class PendingPlatformControl implements PlatformControl {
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
class DeferredPlatformControl implements PlatformControl {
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
}

/// Windows-local Trendyol GO control until the cloud provider path (#50)
/// is verified. Uses the PC's own credentials and only the documented
/// endpoints: `GET .../stores` (read-back, `workingStatus`) and
/// `PUT .../stores/{id}/status` (OPEN/CLOSED). Rules:
///  * `load` never calls the provider (the Ana Sayfa widget polls it);
///  * a command first reads the store back and refuses unless the live
///    status still equals what the operator saw (`expected`);
///  * exactly one restaurant must be returned for the supplier, otherwise
///    nothing is changed (no guessing which branch);
///  * after the PUT the store is read back; only that readback is shown
///    as the new status. Nothing is retried.
/// Yemeksepeti and Migros Yemek stay on [PendingPlatformControl].
class LocalTrendyolPlatformControl implements PlatformControl {
  LocalTrendyolPlatformControl({
    required this.fallback,
    required this.api,
    required this.admin,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final PlatformControl fallback;
  final TgoReviewApi? Function() api;
  final TgoMealAdmin? Function() admin;
  final DateTime Function() _now;

  PlatformWorking _working = PlatformWorking.unknown;
  String? _storeId, _storeName, _note;
  DateTime? _verifiedAt;
  final List<PlatformAuditEntry> _audit = [];
  bool _operationInFlight = false;

  static const _tgo = 'trendyol_go';

  @override
  Future<List<PlatformCard>> load() async {
    final base = await fallback.load();
    final reader = api();
    if (reader == null) return base;
    final card = PlatformCard(
      provider: _tgo,
      connection: PlatformConnection.connected,
      working: _working,
      verifiedStoreId: _storeId,
      verifiedStoreName: _storeName,
      lastVerifiedAt: _verifiedAt,
      audit: List.unmodifiable(_audit.reversed.take(5)),
      canToggleStore: admin() != null,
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
          : 'Hesapta birden fazla restoran var; hangisinin değişeceği doğrulanamadığı için Aç/Kapat kapalı.';
      _working = PlatformWorking.unknown;
      _storeId = null;
      _storeName = null;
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
    _verifiedAt = _now().toUtc();
    return store;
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
  Future<void> setStoreStatus(String provider, PlatformWorking target,
      {required PlatformWorking expected}) async {
    if (provider != _tgo) {
      return fallback.setStoreStatus(provider, target, expected: expected);
    }
    if (_operationInFlight) {
      throw const PlatformUnavailable('Durum doğrulanıyor. Biraz sonra tekrar deneyin.');
    }
    _operationInFlight = true;
    try {
      if (target == PlatformWorking.unknown || target == expected) {
        throw const PlatformUnavailable('Geçersiz Aç/Kapat isteği.');
      }
      final writer = admin();
      if (writer == null) {
        throw const PlatformUnavailable('Trendyol GO API bilgileri bu bilgisayarda kayıtlı değil.');
      }
      final before = await _read();
      if (before == null || _working == PlatformWorking.unknown) {
        throw PlatformUnavailable(_note ?? 'Güncel durum doğrulanamadı.');
      }
      if (_working != expected) {
        throw const PlatformUnavailable('Restoran durumu bu arada değişti. Yenileyip tekrar deneyin.');
      }
      final id = int.tryParse(before.id);
      if (id == null) throw const PlatformUnavailable('Restoran kimliği geçersiz.');
      final from = PlatformCard.workingWire(_working);
      final to = PlatformCard.workingWire(target);
      String outcome;
      try {
        await writer.updateStoreStatus(
            storeId: id, open: target == PlatformWorking.open);
        await _read();
        outcome = _working == target ? 'confirmed' : 'unconfirmed';
      } on FormatException catch (e) {
        _audit.add(PlatformAuditEntry(at: _now().toUtc().toIso8601String(),
            actor: 'Windows POS', action: 'store_status', oldStatus: from,
            newStatus: to, outcome: 'failed'));
        throw PlatformUnavailable(e.message);
      }
      _audit.add(PlatformAuditEntry(at: _now().toUtc().toIso8601String(),
          actor: 'Windows POS', action: 'store_status', oldStatus: from,
          newStatus: to, outcome: outcome));
      if (outcome != 'confirmed') {
        throw const PlatformUnavailable(
            'Platform isteği kabul etti ama durum henüz doğrulanamadı. Biraz sonra Yenile\'ye basın.');
      }
    } finally {
      _operationInFlight = false;
    }
  }
}
