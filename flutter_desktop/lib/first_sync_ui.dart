/// Ayarlar › Bulut & Senkronizasyon › İlk Senkronizasyon (Windows only).
///
/// Four honest steps, each gated by the previous one:
/// 1. Bulut bağlantısı — a scoped Windows agent must be enrolled.
/// 2. Anlık görüntü — identities are prepared and the snapshot is built
///    with the live-sync serializers; counts and refused records are shown.
/// 3. Dondur — the owner freezes it (manifest fixed, outbox on).
/// 4. Yedek + Başlat — a fresh encrypted backup (written and verified) is
///    taken AFTER freezing, so it covers the snapshot; then the upload runs
///    and can be resumed or cancelled. Nothing is sent before step 4.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as paths;
import 'package:sqlite3/sqlite3.dart' show Database;

import 'agent_setup_ui.dart';
import 'backup_service.dart';
import 'first_sync_reconcile.dart';
import 'initial_sync.dart';
import 'initial_sync_snapshot.dart';
import 'initial_sync_transport.dart';
import 'supabase_agent_transport.dart';
import 'windows_vault.dart';
import 'pos_store.dart';
import 'sync_outbox.dart';

const firstSyncCategoryNames = <String, String>{
  'employees': 'Çalışanlar',
  'typed_catalog': 'Menü ve kategoriler',
  'shiftPlans': 'Vardiya planları',
  'shifts': 'Mesai kayıtları',
  'timesheetWeeks': 'Haftalık mesailer',
  'typed_order': 'Siparişler',
  'typed_platform': 'Online platform siparişleri',
  'typed_print': 'Fiş kayıtları',
  'typed_finance': 'Giderler ve finans',
  'typed_ledger': 'Kasa ve ödemeler',
  'workforceSummaries': 'Personel özetleri',
  'qrMenuState': 'QR menü durumu',
  'dailyReports': 'Gün sonu raporları',
  'notifications': 'Bildirimler',
};

const _sourceNames = <String, String>{
  'trendyolGoOrders': 'Trendyol Go siparişi',
  'orders': 'Sipariş',
  'deletedOrders': 'Silinmiş sipariş',
};

class FirstSyncController extends ChangeNotifier {
  FirstSyncController({
    required this.db,
    required this.store,
    required this.backup,
    required this.transport,
    DateTime Function()? clock,
    this.requireCloudAuthority = false,
  }) : _clock = clock ?? (() => DateTime.now().toUtc()) {
    createInitialSyncTables(db);
    plan = currentInitialSyncPlan(db);
  }

  /// Production wiring: the store's own database connection (no second
  /// handle that would keep the file open) and the scoped agent credentials
  /// from this Windows user's DPAPI vault.
  factory FirstSyncController.forStore(PosStore store, BackupService backups) =>
      FirstSyncController(
        db: store.authDatabase,
        store: store,
        requireCloudAuthority: true,
        backup: () => backups.runNow(reason: 'first_sync'),
        transport: () async {
          if (!Platform.isWindows) return null;
          final credentials = await AgentCredentials.load(WindowsVault(agentVaultFile(store.filePath)));
          return credentials == null ? null
              : AgentInitialSyncTransport.over(SupabaseAgentTransport(credentials));
        },
      );

  static File agentVaultFile(String databasePath) => File(paths.join(
      Platform.environment['APPDATA'] ?? paths.dirname(databasePath),
      'NohutFalafel', 'cloud-agent.dpapi'));

  final Database db;
  final PosStore store;
  final Future<BackupRunResult> Function() backup;

  /// Null while no Windows agent is enrolled.
  final Future<InitialSyncTransport?> Function() transport;
  final DateTime Function() _clock;
  final bool requireCloudAuthority;

  SnapshotBuild? build;
  int? builtRevision;
  String? builtAuthorityEpoch;
  InitialSyncPlan? plan;
  bool busy = false, connected = false;
  String message = '';
  ReconciliationReport? reconciliation;
  int uploaded = 0, total = 0;

  bool get planOpen => plan != null && (plan!.status == 'planned' || plan!.status == 'uploading');
  bool get active => plan?.status == 'active';

  Future<T?> _guard<T>(Future<T> Function() action) async {
    if (busy) return null;
    busy = true;
    notifyListeners();
    try {
      return await action();
    } on InitialSyncException catch (e) {
      message = e.message;
    } on FormatException catch (e) {
      message = 'Hazırlık tamamlanamadı: ${e.message}';
    } on Object catch (e) {
      // Never swallow a failure silently: show the kind of error (no data) next to the action.
      message = 'Beklenmeyen hata (${e.runtimeType}). Kayıtlarınız değişmedi; tekrar deneyin. '
          'Sürerse Ayarlar › Yedekleme\'den yedek alıp destek isteyin.';
    } finally {
      busy = false;
      plan = currentInitialSyncPlan(db);
      notifyListeners();
    }
    return null;
  }

  Future<void> checkConnection() => _guard(() async {
    connected = await transport() != null;
    message = connected ? '' : 'Bu bilgisayar henüz buluta kayıtlı değil.';
  });

  /// Step 2: identities, then a snapshot of the current revision.
  Future<void> prepare() => _guard(() async => _prepareNow());

  void _prepareNow({String? cloudEpoch}) {
    store.prepareCloudOrderIdentities();
    final snap = store.read();
    builtAuthorityEpoch = cloudEpoch ?? syncStateValue(db, 'authority_epoch') ?? 'unplanned';
    build = buildSnapshotCategories(db, state: snap.data, revision: snap.revision,
        sourceUpdatedAt: snap.updatedAt,
        authorityEpoch: builtAuthorityEpoch!,
        now: _clock());
    builtRevision = snap.revision;
    message = '';
  }

  /// Step 3: freeze. Refuses (stale) if the POS changed since [prepare].
  Future<void> freeze() => _guard(() async {
    if (planOpen || active) {
      message = 'Anlık görüntü zaten donduruldu; yeniden dondurulmaz.';
      return;
    }
    final t = await transport();
    String? cloudEpoch;
    if (t != null) {
      final remote = await t.status();
      if (blocksNewInitialSync(remote)) {
        orphanedOwnPlan = plan?.status == 'aborted' && remote['migration_id'] == plan?.migrationId;
        message = orphanedOwnPlan
            ? 'Bu bilgisayarın eski, boş planı bulutta açık kalmış. "Eski planı güvenle kapat" ile kapatın.'
            : initialSyncConflictMessage;
        return;
      }
      final value = remote['authority_epoch'];
      if (value is String) {
        cloudEpoch = value.replaceAll('-', '').toLowerCase();
        if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(cloudEpoch)) {
          throw const InitialSyncException('invalid_cloud_authority', 'Bulut yetki dönemi doğrulanamadı.');
        }
        if (remote['checkpoint'] != null &&
            syncStateValue(db, 'authority_epoch')?.replaceAll('-', '').toLowerCase() != cloudEpoch) {
          throw const InitialSyncException('authority_recovery_required', 'Bulut senkronizasyon geçmişi var. Destek ile doğrulayın.');
        }
      } else if (requireCloudAuthority) {
        throw const InitialSyncException('missing_cloud_authority', 'Bulut yetki dönemi okunamadı.');
      }
    } else if (requireCloudAuthority) {
      throw const InitialSyncException('cloud_connection_required', 'Bulut bağlantısı olmadan plan dondurulamaz.');
    }
    var b = build, rev = builtRevision;
    if (b == null || rev == null || (cloudEpoch != null && builtAuthorityEpoch != cloudEpoch)) {
      // The preview was lost (e.g. a failed attempt): prepare again, then freeze that exact snapshot.
      _prepareNow(cloudEpoch: cloudEpoch);
      b = build;
      rev = builtRevision;
      if (b == null || rev == null) return;
    }
    try {
      planInitialSync(db, snapshotRevision: rev, categories: b.categories, clock: _clock,
          cloudAuthorityEpoch: cloudEpoch);
    } on InitialSyncException catch (e) {
      if (e.code != 'stale_snapshot') rethrow;
      // The POS changed since the preview. One bounded retry on a fresh snapshot, never over a frozen plan.
      build = null;
      builtRevision = null;
      _prepareNow(cloudEpoch: cloudEpoch);
      final b2 = build, rev2 = builtRevision;
      if (b2 == null || rev2 == null) return;
      planInitialSync(db, snapshotRevision: rev2, categories: b2.categories, clock: _clock,
          cloudAuthorityEpoch: cloudEpoch);
    }
    message = 'Anlık görüntü donduruldu. Şimdi yedek alıp başlatabilirsiniz.';
  });

  /// Step 4: backup (first time) and upload; also used to resume.
  Future<void> start() => _guard(() async {
    final t = await transport();
    if (t == null) {
      connected = false;
      message = 'Bu bilgisayar henüz buluta kayıtlı değil.';
      return;
    }
    connected = true;
    VerifiedBackup? proof;
    if (plan?.backupId == null) {
      final r = await backup();
      final m = r.manifest;
      if (!r.ok || m == null) {
        message = 'Yedek alınamadı, senkronizasyon başlamadı: ${r.message}';
        return;
      }
      proof = VerifiedBackup(backupId: m.backupId, revision: m.revision);
    }
    final p = await InitialSyncRunner(db, t, clock: _clock).run(backup: proof,
        onProgress: (u, n) {
      uploaded = u;
      total = n;
      notifyListeners();
    });
    uploaded = p.uploaded == 0 ? uploaded : p.uploaded;
    total = p.total == 0 ? total : p.total;
    message = switch (p.outcome) {
      InitialSyncOutcome.active => 'İlk senkronizasyon tamamlandı. Değişiklikler artık buluta gidiyor.',
      _ => p.message,
    };
    if (p.outcome == InitialSyncOutcome.active) await _reconcile(t);
  });

  Future<void> _reconcile(InitialSyncTransport t) async {
    final id = currentInitialSyncPlan(db)?.migrationId;
    if (id == null) return;
    try {
      reconciliation = reconcileFirstSync(db, id, await t.status(migrationId: id));
    } on Object {
      reconciliation = null;
      message = '$message Mutabakat şimdi okunamadı; "Mutabakatı kontrol et" ile tekrar deneyin.';
    }
  }

  /// Read-only check, also usable later (e.g. after a restore).
  Future<void> reconcileNow() => _guard(() async {
    final t = await transport();
    if (t == null) {
      message = 'Bulut bağlantısı yok.';
      return;
    }
    await _reconcile(t);
  });

  /// One click: prepare → freeze → backup → upload → activate. Resumes an
  /// open plan; never re-prepares over an existing frozen plan.
  Future<void> oneClick() async {
    if (busy || active) return;
    await checkConnection();
    if (!connected) return;
    if (!planOpen) {
      await prepare();
      if (build == null) return;
      await freeze();
      if (!planOpen) return;
    }
    await start();
  }

  /// Set when a freeze found this computer's own, locally closed plan still
  /// open in the cloud (the stuck shape after an older client auto-closed it).
  bool orphanedOwnPlan = false;

  /// True when the guarded recovery may be offered.
  bool get recoverable {
    final p = plan;
    if (p == null || !InitialSyncRunner.canRecover(p)) return false;
    return p.status == 'aborted' ? orphanedOwnPlan : true;
  }

  /// Owner-pressed, after confirmation: takes a verified backup, then safely
  /// retires an unbound plan (see [InitialSyncRunner.recoverUnboundPlan]).
  Future<void> recover() => _guard(() async {
    final t = await transport();
    if (t == null) {
      message = 'Bulut bağlantısı yok; hiçbir şey değiştirilmedi.';
      return;
    }
    final b = await backup();
    final m = b.manifest;
    if (!b.ok || m == null) {
      message = 'Yedek alınamadı; hiçbir şey değiştirilmedi: ${b.message}';
      return;
    }
    final r = await InitialSyncRunner(db, t, clock: _clock)
        .recoverUnboundPlan(backup: VerifiedBackup(backupId: m.backupId, revision: m.revision));
    if (currentInitialSyncPlan(db)?.lastError == 'unbound_local_epoch') {
      orphanedOwnPlan = false;
      build = null;
      builtRevision = null;
      builtAuthorityEpoch = null;
      uploaded = 0;
      total = 0;
    }
    message = r.message;
  });

  Future<void> cancel() => _guard(() async {
    final t = await transport();
    if (t == null) {
      message = 'Bulut bağlantısı yok; iptal buluta iletilemedi.';
      return;
    }
    await InitialSyncRunner(db, t, clock: _clock).abort();
    build = null;
    builtRevision = null;
    message = active ? 'Senkronizasyon bulutta zaten tamamlanmıştı.' : 'İlk senkronizasyon iptal edildi.';
  });
}

class FirstSyncPanel extends StatefulWidget {
  const FirstSyncPanel({super.key, required this.controller, this.provision});
  final FirstSyncController controller;
  /// Null hides the one-time setup card (tests / non-Windows).
  final ProvisionAction? provision;
  @override
  State<FirstSyncPanel> createState() => _FirstSyncPanelState();
}

class _FirstSyncPanelState extends State<FirstSyncPanel> {
  FirstSyncController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    c.checkConnection();
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Widget _step(int n, String title, String hint, {required bool done, required bool current,
      List<Widget> children = const []}) {
    final scheme = Theme.of(context).colorScheme;
    final color = done ? scheme.primary : current ? scheme.secondary : scheme.outline;
    return Card(
      key: ValueKey('first-sync-step-$n'),
      child: Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 14), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CircleAvatar(radius: 13, backgroundColor: color,
            child: done ? Icon(Icons.check, size: 16, color: scheme.onPrimary)
                : Text('$n', style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w800, fontSize: 13))),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
        ]),
        Padding(padding: const EdgeInsets.only(left: 36, top: 4),
          child: Text(hint, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13))),
        if (children.isNotEmpty)
          Padding(padding: const EdgeInsets.only(left: 36, top: 10), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: children)),
      ])),
    );
  }

  Future<void> _confirmRecover() async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Eski planı güvenle kapat'),
      content: const Text('Bu plan, bulutun tanımadığı bir yetki dönemiyle dondurulmuş ve hiçbir veri gönderilmemiş. '
          'Önce şifreli yedek alınıp doğrulanır. Bulut planı yalnızca boşsa kapatılır; bilgisayardaki siparişler, '
          'menü ve kasa kayıtları değişmez. Ardından ilk senkronizasyonu yeniden başlatırsınız.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('first-sync-recover-confirm'),
          onPressed: () => Navigator.pop(ctx, true), child: const Text('Kapat')),
      ],
    ));
    if (ok == true) await c.recover();
  }

  Widget _summary(SnapshotBuild b) {
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final cat in b.categories)
          Chip(key: ValueKey('first-sync-cat-${cat.name}'), visualDensity: VisualDensity.compact,
            label: Text('${firstSyncCategoryNames[cat.name] ?? cat.name}: ${cat.events.length}')),
      ]),
      if (b.rejected.isNotEmpty) ...[
        const SizedBox(height: 10),
        Container(
          key: const ValueKey('first-sync-rejected'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Buluta gönderilemeyecek kayıtlar',
              style: TextStyle(fontWeight: FontWeight.w800, color: scheme.onErrorContainer)),
            const SizedBox(height: 4),
            for (final e in b.rejected.entries)
              Text('${_sourceNames[e.key] ?? e.key}: ${e.value.length} kayıt '
                  '(örn. ${e.value.keys.first} — ${e.value.values.first})',
                style: TextStyle(color: scheme.onErrorContainer, fontSize: 13)),
            const SizedBox(height: 4),
            Text('Bu kayıtlar bilgisayarda olduğu gibi kalır; yalnızca bulutta görünmez.',
              style: TextStyle(color: scheme.onErrorContainer, fontSize: 12.5)),
          ]),
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final b = c.build;
    final frozen = c.planOpen || c.active;
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!c.connected && widget.provision != null)
        AgentSetupCard(provision: widget.provision!, onDone: c.checkConnection),
      if (c.connected && !c.active)
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Tek tuşla ilk senkronizasyon', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 4),
          const Text('Şifreli yedek otomatik alınıp doğrulanır; veriler hazırlanır, gönderilir, doğrulanır ve etkinleştirilir. '
              'Yarıda kalırsa buradan devam edilir.'),
          const SizedBox(height: 10),
          FilledButton.icon(key: const ValueKey('first-sync-one-click'),
            onPressed: c.busy ? null : c.oneClick,
            icon: const Icon(Icons.cloud_sync_outlined),
            label: Text(c.plan?.status == 'uploading' ? 'Devam Et' : 'İlk Senkronizasyonu Başlat')),
        ]))),
      _step(1, 'Bulut bağlantısı',
        c.connected ? 'Bu bilgisayar buluta kayıtlı.' : 'Önce bu bilgisayarı sahibin hesabıyla buluta kaydedin.',
        done: c.connected, current: !c.connected),
      _step(2, 'Anlık görüntü',
        'Siparişler, menü, personel ve kasa kayıtları canlı senkronizasyonla aynı biçimde hazırlanır. Hiçbir şey gönderilmez.',
        done: b != null || frozen, current: c.connected && b == null && !frozen, children: [
          if (b != null && !frozen) _summary(b),
          if (!frozen)
            Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(
              key: const ValueKey('first-sync-prepare'),
              onPressed: c.busy ? null : c.prepare,
              icon: const Icon(Icons.inventory_2_outlined),
              label: Text(b == null ? 'Hazırla' : 'Yeniden hazırla'))),
        ]),
      _step(3, 'Dondur',
        'Bu andaki veriler sabitlenir. Sonraki her değişiklik, tamamlandıktan sonra ayrıca gönderilir.',
        done: frozen, current: b != null && !frozen, children: [
          if (b != null && !frozen)
            FilledButton.icon(
              key: const ValueKey('first-sync-freeze'),
              onPressed: c.busy ? null : c.freeze,
              icon: const Icon(Icons.lock_clock_outlined),
              label: Text('${b.eventCount} kaydı dondur')),
          if (c.busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
          if (!frozen && c.message.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(c.message,
              key: const ValueKey('first-sync-freeze-message'), style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      _step(4, 'Yedek al ve gönder',
        'Önce şifreli yedek alınıp doğrulanır. Gönderim yarıda kalırsa kaldığı yerden devam eder.',
        done: c.active, current: c.planOpen, children: [
          if (c.planOpen || c.active) ...[
            if (c.total > 0)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                LinearProgressIndicator(key: const ValueKey('first-sync-progress'),
                  value: c.total == 0 ? null : c.uploaded / c.total, minHeight: 6,
                  borderRadius: BorderRadius.circular(3)),
                const SizedBox(height: 4),
                Text('${c.uploaded} / ${c.total} parti', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5)),
              ])),
            if (c.planOpen)
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  key: const ValueKey('first-sync-start'),
                  onPressed: c.busy || !c.connected ? null : c.start,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(c.plan?.status == 'uploading' ? 'Devam et' : 'Yedek al ve başlat')),
                TextButton(
                  key: const ValueKey('first-sync-cancel'),
                  onPressed: c.busy ? null : c.cancel,
                  child: const Text('İptal et')),
              ]),
          ],
        ]),
      if (c.recoverable)
        Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('first-sync-recover'),
            onPressed: c.busy ? null : _confirmRecover,
            icon: const Icon(Icons.restart_alt),
            label: const Text('Eski planı güvenle kapat')))),
      if (c.busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
      if (c.reconciliation != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(c.reconciliation!.summary,
          key: const ValueKey('first-sync-reconciliation'),
          style: TextStyle(fontWeight: FontWeight.w700, color: c.reconciliation!.ok ? scheme.primary : scheme.error))),
      if (c.active)
        Align(alignment: Alignment.centerLeft, child: TextButton(
          key: const ValueKey('first-sync-reconcile'),
          onPressed: c.busy ? null : c.reconcileNow, child: const Text('Mutabakatı kontrol et'))),
      if (c.message.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(c.message,
          key: const ValueKey('first-sync-message'),
          style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onSurface))),
      if (c.plan?.lastError != null && c.planOpen)
        Text('Son hata: ${c.plan!.lastError}', style: TextStyle(color: scheme.error, fontSize: 12.5)),
    ]);
  }
}
