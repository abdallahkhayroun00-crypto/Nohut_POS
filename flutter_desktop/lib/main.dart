import 'dart:io' show Directory, Platform, File;
import 'package:path/path.dart' as paths;
import 'reservation_pilot.dart';
import 'reservation_checkin.dart' show createStaffReservation, linkSeatedReservation;
import 'reservation_form.dart';
import 'reservation_cloud_bridge.dart';
import 'reservations_panel.dart';
import 'history_entry.dart';
import 'order_reporting.dart';
import 'package:nohut_core/reservation_rules.dart' show ReservationException;
import 'package:nohut_core/management_sections.dart';
import 'order_actions.dart';
import 'discount_dialog.dart';
import 'product_customization.dart';
import 'wrap_board.dart';
import 'service_metrics.dart';
import 'simple_settings.dart';
import 'sync_alert.dart';
import 'qr_menu_management.dart';
import 'customer_accounts.dart';
import 'open_accounts_ui.dart';
import 'group_payments.dart';
import 'trendyol_go_readonly.dart';
import 'trendyol_returns.dart';
import 'trendyol_returns_ui.dart';
import 'trendyol_go_ui.dart';
import 'overview_metrics.dart';
import 'overview_panel.dart';
import 'tables_panel.dart';
import 'finance_ui.dart';
import 'order_alerts.dart';
import 'staff_order_popup.dart';
import 'event_popup.dart';
import 'online_order_alarm.dart';
import 'online_orders.dart';
import 'google_business.dart';
import 'google_business_ui.dart';
import 'market_prices.dart';
import 'market_price_tracking.dart';
import 'card_terminal.dart';

import 'dart:async';
import 'dart:collection';

import 'receipt_printer.dart';
import 'receipt_language.dart';
import 'slip_dialog.dart';
import 'qr_menu_sync.dart';
import 'qr_menu_remote.dart';
import 'qr_publisher_client.dart';
import 'qr_publisher_service.dart';

import 'dart:convert';
import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:nohut_core/dish_options.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'brand.dart';
import 'live_orders_panel.dart';
import 'ledger_ui.dart';
import 'nohut_ui.dart';
import 'payment_dialog.dart';
import 'floor_plan.dart';
import 'lan_server.dart';
import 'internet_state.dart';
import 'pos_check.dart';
import 'printer_management.dart' show enumerateWindowsPrinters;
import 'receipt_settings.dart' show unclearPrintJobs;
import 'service_watch.dart';
import 'pos_logic.dart';
import 'pos_notices.dart';
import 'campaign_menu.dart';
import 'pos_store.dart';
import 'products_section.dart';
import 'sold_out_today.dart';
import 'stock.dart';
import 'pos_update.dart';
import 'operations.dart';
import 'operations_ui.dart';
import 'backup_container.dart';
import 'backup_service.dart';
import 'backup_ui.dart';
import 'platform_workflows.dart';
import 'work_import.dart' show windowsOwnerEmployeeIds;
import 'order_ledger_ui.dart';
import 'review_sync_service.dart';
import 'trendyol_admin.dart' show TgoMealAdmin;
import 'tgo_review_api.dart';
import 'local_accounts.dart';
import 'payroll.dart' show ensureOwnerPayrollDefault;
import 'lan_auth_gate.dart';
import 'accounts_ui.dart';
import 'staff_cloud_invite_service.dart';
import 'notification_events.dart';
import 'notifications_ui.dart';
import 'agent_setup_ui.dart';
import 'shared_integration_owner_ui.dart';
import 'secondary_integration_ui.dart';
import 'first_sync_ui.dart';
import 'incremental_sync_runtime.dart';
import 'cloud_device_approval.dart';
import 'remote_commands.dart' show CommandOutcome, RemoteCommandWorker, isReplayableCommand, replayConfirmedCommand;
import 'supabase_agent_transport.dart';
import 'ui_zoom.dart';
import 'windows_autostart.dart';
import 'windows_toasts.dart';
import 'windows_vault.dart';
import 'incremental_sync_status.dart';
import 'platform_management.dart';
import 'platform_management_ui.dart';
import 'test_build.dart';
import 'test_build_seed.dart';
import 'windows_pin_lock.dart';
import 'cloud_notifications_report.dart';
import 'cloud_pin_check.dart';
import 'cloud_projection_reporter.dart';
import 'staff_hub.dart';
import 'staff_profiles.dart';
import 'staff_slip.dart';
import 'staff_stats.dart';
import 'staff_qr_dialog.dart';
import 'desktop_authority.dart';
import 'remote_windows_app.dart';
import 'remote_windows_supabase.dart';
import 'remote_windows_dashboard.dart';
import 'notice.dart';

part 'order_composer.dart';

const dark = NohutBrand.green;
const cream = NohutBrand.cream;
const emerald = NohutBrand.success;

void main([List<String> arguments = const []]) {
  WidgetsFlutterBinding.ensureInitialized();
  // Windows starts it in System32; the shortcut starts it in its own folder.
  if (arguments.contains(WindowsAutostart.argument)) {
    try { Directory.current = File(Platform.resolvedExecutable).parent; } catch (_) { /* keep */ }
  }
  if (isRemoteWindowsLaunch(arguments)) {
    final api = nohutTestBuild ? null : configuredRemoteWindowsOwner();
    runApp(RemoteWindowsApp(auth: api, authenticatedBuilder: api == null ? null :
      (_) => RemoteWindowsDashboard(api: api)));
    return;
  }
  if (nohutTestBuild) {
    installTestBuildGuards();
    prepareTestBuildStore();
  }
  runApp(NohutFalafelApp(requirePin: !nohutTestBuild,
      authority: DesktopAuthority.fromArguments(arguments)));
}

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.category,
    this.price,
    this.active = true,
    this.image,
    this.descriptionTr,
    this.displayNameAr,
    this.displayNameEn,
    this.campaignData,
  });
  final Json? campaignData;
  final int id;
  final String name;
  final String category;
  final double? price;
  final bool active;
  final String? image, descriptionTr, displayNameAr, displayNameEn;
}

class OrderRequest {
  const OrderRequest({
    required this.source,
    required this.table,
    required this.pickupChannel,
    this.serviceMode = 'Paket',
    required this.lines,
    this.customer = const {},
    this.expectedTableOrderId,
    this.staffId,
  });
  final String source;
  final int? table;
  final String pickupChannel;
  final String serviceMode;
  final List<Json> lines;
  final Json customer;
  final int? expectedTableOrderId;
  /// Explicit active employee for new orders entered on the cashier PC.
  /// Existing table additions retain the original order owner.
  final int? staffId;
}

class NohutFalafelApp extends StatelessWidget {
  const NohutFalafelApp({
    super.key,
    this.databaseFile,
    this.startServer = true,
    this.inposGateway,
    this.requirePin = false,
    this.authority = DesktopAuthority.primary,
  });
  final DesktopAuthority authority;
  /// The real app asks for the 4-digit Windows PIN once per start; tests do not.
  final bool requirePin;
  final InposGateway? inposGateway;
  final String? databaseFile;
  final bool startServer;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: nohutTestBuild ? 'Nohut Falafel · TEST' : 'Nohut Falafel · Yönetici Paneli',
    theme: NohutBrand.theme(),
    builder: nohutTestBuild ? (context, child) => UiZoom(child: Column(children: [
      Material(color: NohutBrand.danger, child: SafeArea(bottom: false, child: SizedBox(
        width: double.infinity, height: 28,
        child: const Center(child: Text(testBuildBanner, key: ValueKey('test-build-banner'),
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)))))),
      Expanded(child: child ?? const SizedBox()),
    ])) : (context, child) => UiZoom(child: child ?? const SizedBox()),
    home: ManagerDesktop(
      databaseFile: databaseFile,
      startServer: startServer,
      inposGateway: inposGateway,
      requirePin: requirePin,
      authority: authority,
    ),
  );
}

class ManagerDesktop extends StatefulWidget {
  const ManagerDesktop({
    super.key,
    this.databaseFile,
    this.startServer = true,
    this.inposGateway,
    this.requirePin = false,
    this.authority = DesktopAuthority.primary,
  });
  final DesktopAuthority authority;
  final bool requirePin;
  final InposGateway? inposGateway;
  final String? databaseFile;
  final bool startServer;
  @override
  State<ManagerDesktop> createState() => _ManagerDesktopState();
}

class _ManagerDesktopState extends State<ManagerDesktop> {
  /// Authoritative services (restore, backups, LAN, printer, delivery
  /// polling, QR publisher, cloud sync, notification writes) run only on the
  /// primary restaurant PC; additional PCs hold a fenced in-memory mirror.
  bool get _authoritative => widget.authority.runsAuthorityServices;
  bool get _runsServices => widget.startServer && _authoritative;
  late final PosStore store;
  late final BackupService backups;
  IncrementalSyncRuntime? _incrementalSync;
  Timer? _projectionTimer;
  CloudProjectionReporter? _reporter;
  final _phoneNotices = CloudNotificationReporter();
  Timer? _reservationTimer;
  Timer? _cloudPhoneTimer;
  final _phoneLists = PhoneListsReporter();
  DateTime? _profilesAt;
  bool _cloudPhoneBusy = false, _linkDialogOpen = false;
  final _linkSeen = <String>{};
  bool _reservationBusy = false;
  String? _staffMirrorSent;
  DateTime _staffMirrorAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _projectionBusy = false;
  bool _incrementalStartupFailed = false;
  FirstSyncController? _firstSync;
  FirstSyncController get firstSync => _firstSync ??= FirstSyncController.forStore(store, backups);

  late final RestoreManager restorer;
  RestoreOutcome? restoreOutcome;
  late final InposPayments inpos;
  bool terminalBusy = false;
  late final ReceiptPrinter receiptPrinter;
  late final PosLanServer lan;
  late final LocalAuth localAuth;
  // Stable callback identity across settings rebuilds; live readiness is
  // checked at each call and again immediately before dispatch.
  late final _staffCloudInviteInspector = nohutTestBuild ? null :
    releasedStaffCloudInviteInspector(store:store,auth:localAuth);
  late final _staffCloudInviteRenewal = nohutTestBuild ? null : releasedStaffCloudInviteRenewal(
    store:store,auth:localAuth,authorityReady:(){
      final runtime=_incrementalSync;
      return mounted&&runtime!=null&&!_incrementalStartupFailed&&
        runtime.active&&!runtime.busy&&runtime.runtimeError==null;
    });
  late final _staffCloudInviteIssuer = nohutTestBuild ? null : releasedStaffCloudInviteIssuer(
    store: store, auth: localAuth, authorityReady: () {
      final runtime = _incrementalSync;
      return mounted && runtime != null && !_incrementalStartupFailed &&
        runtime.active && !runtime.busy && runtime.runtimeError == null;
    });
  late final QrMenuAutoSync qrSync;
  late final TrendyolGoReadonly tgo;
  /// One source for Platform Yönetimi and the Ana Sayfa quick widget.
  late final PlatformControl platformControl = LocalTrendyolPlatformControl(
    fallback: PendingPlatformControl(tgo: tgo),
    api: () {
      final c = tgo.credentials;
      if (!_runsServices || nohutTestBuild || !tgo.localTransportAllowed || !TrendyolGoReadonly.liveSyncEnabled || c == null || !c.valid) return null;
      return TgoReviewApi(c.supplierId, tgoHttpGet(c));
    },
    admin: () {
      final c = tgo.credentials;
      if (!_runsServices || nohutTestBuild || !tgo.localTransportAllowed || !TrendyolGoReadonly.writeEnabled || !TrendyolGoReadonly.liveSyncEnabled ||
          c == null || !c.valid) return null;
      return TgoMealAdmin(c);
    },
    auditFile: () => store.isMirror ? null
        : File(paths.join(paths.dirname(store.filePath), 'platform-audit.json')),
  );
  late final ReviewSyncService reviewSync;
  final List<Json> _pendingReviewPopups = [];
  Timer? _reviewPopupTimer;
  late final OnlineOrderSoundPlayer onlineSound;
  late final OnlineOrderAlarm onlineAlarm;
  late final GoogleBusiness google;
  late final MarketPriceClient marketApi;
  Timer? _marketPriceTimer, _staffSlipTimer;
  bool _staffSlipBusy = false;
  Timer? _midnightTimer;
  Timer? _serviceTimer, _notificationTimer;
  final Set<String> seenNotices = {};
  Json? latestNotice;
  final Queue<Json> _staffPopupQueue = Queue<Json>();
  bool _staffPopupOpen = false;
  final Queue<PosEvent> _eventPopupQueue = Queue<PosEvent>();
  bool _eventRetry = false;
  bool _marketPopupOpen = false;
  final Set<String> _seenMarketPopupIds = {};
  bool orderModalOpen = false;
  String businessDay = istanbulDay(DateTime.now());
  List<Product> menu = const [];
  String page = 'dashboard';
  String localView = 'plan';
  int? selectedTable, selectedOrder;
  bool floorEditing = false;
  Map<int, Rect> draftFloor = {...floorDefaults};
  String orderFilter = 'Tümü';
  String orderSearch = '',
      orderStatus = '',
      orderStaff = '',
      orderFrom = istanbulDay(DateTime.now()),
      orderTo = istanbulDay(DateTime.now());

  static const _sectionIcons = <IconData>[
    Icons.dashboard_outlined, Icons.table_restaurant_outlined,
    Icons.delivery_dining_outlined, Icons.toggle_on_outlined, Icons.star_outline, Icons.storefront_outlined,
    Icons.menu_book_outlined, Icons.account_balance_wallet_outlined,
    Icons.point_of_sale_outlined, Icons.bar_chart_outlined,
    Icons.account_balance_wallet_outlined, Icons.trending_up_outlined,
    Icons.settings_outlined,
  ];
  // Kasa & Ödemeler lives inside Masalar & Siparişler on Windows
  // ("Ödeme Bekleyen" tab); the shared list keeps it for the Android app.
  // Rezervasyonlar is a Windows section of its own right after Masalar &
  // Siparişler (owner 2026-12-18); the shared Android list is unchanged.
  static final sections = [
    for (var i=0;i<managementSections.length;i++)
      // Owner 2026-12-22: Raporlar and Finans are one section on Windows.
      if (!const {'payments', 'reports'}.contains(managementSections[i].$1)) ...[
        (managementSections[i].$1,
          managementSections[i].$1 == 'finance' ? Icons.bar_chart_outlined : _sectionIcons[i],
          managementSections[i].$1 == 'finance' ? 'Finans & Raporlar' : managementSections[i].$2),
        if (managementSections[i].$1 == 'tables')
          ('reservations', Icons.event_seat_outlined, 'Rezervasyonlar'),
        // Owner 2026-12-21: every order of the period in one list + PDF.
        if (managementSections[i].$1 == 'finance') ...[
          ('all-orders', Icons.receipt_long_outlined, 'Tüm Siparişler'),
          // Owner 2026-12-22: everything about the staff, out of Ayarlar.
          ('staff', Icons.groups_2_outlined, 'Personel'),
          // Owner 2026-12-22: best sellers of every channel, weak products, stock.
          ('products', Icons.inventory_2_outlined, 'Ürünler & Stok'),
        ],
      ],
  ];

  @override
  void initState() {
    super.initState();
    // A restore staged by the owner is applied BEFORE the database opens
    // (spec V5.1 §12.1); failures roll back and keep the current data.
    final databasePath =
        _authoritative ? PosStore.resolvePath(widget.databaseFile) : ':memory:';
    restorer = RestoreManager(databasePath);
    restoreOutcome = _authoritative ? restorer.applyPending() : null;
    store = _authoritative ? PosStore(databaseFile: databasePath) : PosStore.mirror();
    backups = BackupService(
      store,
      keyStore: DpapiRecoveryKeyStore(databasePath),
      appVersion: '2.0.0',
    );
    marketApi = MarketPriceClient();
    final initial = store.read(), migrated = copyJson(initial.data);
    final settings =
        migrated.putIfAbsent('settings', () => <String, dynamic>{}) as Map;
    final zoom = uiZoomOf(settings);
    WidgetsBinding.instance.addPostFrameCallback((_) => uiZoom.value = zoom);
    // One-time move away from the old forced "print on payment only"
    // policy: every order prints one Sipariş Fişi again. Afterwards the
    // "Otomatik Masa / Gel-Al Fişi" switch alone decides; the start time
    // stops old queued jobs from printing.
    if (settings['receiptPolicyVersion'] != 2) {
      settings.remove('receiptPolicy');
      settings['autoPrint'] = true;
      settings['autoPrintEnabledAt'] = DateTime.now().toUtc().toIso8601String();
      settings['receiptPolicyVersion'] = 2;
    }
    if (settings['manualPrintOnlyVersion'] != 1) {
      // Owner decision 2026-11-29: printing only on request. Jobs that were
      // still waiting from the automatic era are NOT printed on upgrade; they
      // stay in the queue list as 'Yazdırılmadı' and wait for Fiş Yazdır.
      settings['autoPrint'] = false;
      settings['manualPrintOnlyVersion'] = 1;
      for (final j in (migrated['printJobs'] as List? ?? const []).whereType<Map>()) {
        if (j['state'] == 'Bekliyor' && j['kind'] != 'paymentReceipt' && j['manualAt'] == null) {
          j['state'] = 'Yazdırılmadı';
        }
      }
    }
    if (_authoritative) store.replace(migrated, initial.revision);
    onlineSound = OnlineOrderSoundPlayer();
    onlineAlarm = OnlineOrderAlarm(
      play: onlineSound.play,
      stopAudio: onlineSound.stop,
    );
    onlineAlarm.setAudioEnabled(settings['onlineOrderSound'] != false);
    inpos = InposPayments(store, widget.inposGateway ?? UnavailableInpos());
    localAuth = LocalAuth(store.authDatabase)..loadSettings();
    windowsOwnerEmployeeIds = localAuth.ownerEmployeeIds;
    if (nohutTestBuild && _authoritative) unawaited(seedTestAccount(localAuth));
    lan = PosLanServer(
      store,
      authGate: LanAuthGate(localAuth, cloudPin: (username, pin) async {
        final credentials = await AgentCredentials.load(
            WindowsVault(FirstSyncController.agentVaultFile(store.filePath)));
        if (credentials == null) return false;
        return CloudPinCheck.http(credentials.url, credentials.publishableKey).matches(username, pin);
      }),
      googleProvider: () => google,
      platformWritable: () => tgo.canWrite && !tgo.writing,
      platformAction: _staffPlatformAction,
      platforms: DeferredPlatformControl(() => platformControl),
      menuRemote: QrMenuRemoteService(
        store,
        publisher: () => QrPublisherClient(store.filePath),
        endpoint: () => QrPublisherClient.configuredEndpoint(store.read().data['settings']?['qrPublisherUrl']),
        syncPos: () => qrSync.syncNow(),
      ),
    );
    receiptPrinter = ReceiptPrinter(store);
    qrSync = QrMenuAutoSync(store);
    tgo = TrendyolGoReadonly(
      store,
      onNewOrders: (orders) {
        if (!mounted) return;
        for (final o in orders) {
          _queueEvent(onlineOrderEvent(o, platform: 'Trendyol Go'));
        }
        _recordNotifications(); // Windows shows it now, not at the next tick
      },
      onNewReturns: (rows) {
        if (!mounted) return;
        final data = store.read().data;
        for (final r in rows) { _queueEvent(returnEvent(r, tgoReturnOrder(data, r), DateTime.now())); }
        _recordNotifications();
      },
      onOrdersSynced: (orders) => onlineAlarm.acceptSnapshot(
        'Trendyol Go',
        orders.where((order) =>
            order['supplierId'] == tgo.credentials?.supplierId).toList(),
      ),
    );
    // Background review sync (spec §23.6.4): independent of the open screen.
    reviewSync = ReviewSyncService(
      store,
      apiFactory: () {
        final c = tgo.credentials;
        if (!tgo.localTransportAllowed || !TrendyolGoReadonly.liveSyncEnabled || c == null || !c.valid) {
          return null;
        }
        return TgoReviewApi(c.supplierId, tgoHttpGet(c));
      },
      onNewReviews: _queueReviewPopups,
    );
    google = GoogleBusiness(
      store.filePath,
      onNewReviews: (count) {
        if (!mounted) return;
        final event = googleReviewEvent(count);
        _queueEvent(event);
        _windowsToast(title: event.title, body: event.subtitle, open: 'google', tag: 'google-reviews', inside: false);
      },
    );
    if (_runsServices) {
      unawaited(tgo.start().then((_) {
        if (mounted) reviewSync.start();
      }));
      _reviewPopupTimer = Timer.periodic(
          const Duration(seconds: 15), (_) => _showReviewPopups());
      unawaited(google.load());
    }
    if (_runsServices) {
      // Check locally every minute; the persisted per-market setting
      // (24h/12h/6h/1h) and lastRefreshAttempt gate actual network requests.
      _marketPriceTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        unawaited(refreshMarketPrices(store, marketApi));
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(refreshMarketPrices(store, marketApi));
      });
    }
    _scheduleIstanbulMidnight();
    if (_runsServices) {
      // Operational notification history (§23.5): derived from committed
      // state with stable ids, so repeated runs never duplicate.
      _notificationTimer = Timer.periodic(const Duration(seconds: 5), (_) => _recordNotifications());
    }
    _serviceTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      if (_runsServices) _warnWaiting();
      if (_runsServices) _warnStock();
      if (_runsServices && _updater.ready) _autoUpdate();
      setState(() {});
    });
    seenNotices.addAll(
      asMaps(store.read().data['staffNotices']).map((n) => '${n['id']}'),
    );
    store.addListener(_staffActivity);
    if (_runsServices) _scheduleMarketPopup();
    if (_runsServices && defaultTargetPlatform == TargetPlatform.windows) {
      backups.startAutomatic();
      if (!nohutTestBuild) {
        _updater.failedBuild = failedUpdate((store.read().data['settings'] as Map?)?[updateAttemptKey], posBuild);
        _updater.start();
        _watchingTouch = true;
        GestureBinding.instance.pointerRouter.addGlobalRoute(_touched);
        HardwareKeyboard.instance.addHandler(_typed);
        _internet.start();
        _welcomeNewBuild();
        // The first minute lets hours written on the phones arrive.
        _staffSlipTimer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(_autoStaffSlips()));
        try {
          final runtime = IncrementalSyncRuntime.open(store.filePath,
            FirstSyncController.agentVaultFile(store.filePath),
            replay: (e) => replayConfirmedCommand(store, e).outcome == CommandOutcome.confirmed,
            replayable: isReplayableCommand,
            localRevision: () => store.read().revision);
          _incrementalSync = runtime;
          store.addListener(runtime.notifyCommitted);
          runtime.start();
          _startProjectionReporter(runtime);
        } catch (_) {
          _incrementalStartupFailed = true;
        }
      }
      // Bring the local QR publisher up quietly (no prompts, no PowerShell
      // window); QR Menü Yönetimi explains anything it cannot fix itself.
      unawaited(QrPublisherSupervisor(
        endpoint: QrPublisherClient.configuredEndpoint(
            store.read().data['settings']?['qrPublisherUrl']),
        client: QrPublisherClient(store.filePath),
      ).ensureRunning().then((d) {
        if (!d.ok) debugPrint('QR publisher: ${d.title}');
      }, onError: (Object e) => debugPrint('QR publisher: $e')));
    }
    if (!_authoritative) store.sealMirror();
    final migrationNotice = store.migrationError != null
        ? 'Veri taşıma yapılmadı, eski biçim korunuyor: ${store.migrationError}'
        : store.preMigrationCopy != null
        ? 'Veriler yeni tablolara taşındı ve birebir doğrulandı. '
          'Güvenlik kopyası: ${store.preMigrationCopy}. Şimdi Ayarlar → '
          'Yedekleme bölümünden şifreli yedek alın.'
        : null;
    if (migrationNotice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _notify(migrationNotice, error: store.migrationError != null);
        }
      });
    }
    if (restoreOutcome?.message.isNotEmpty == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _notify(restoreOutcome!.message, error: !restoreOutcome!.applied);
        }
      });
    }
    // Migration completes before the print worker can inspect old jobs.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Menu initialization precedes staff order acceptance.
      unawaited(_startLan());
    });
  }

  /// Publishes the sales / team-performance projections the apps read from the
  /// cloud. Only after the first sync is active; failures retry silently.
  void _startProjectionReporter(IncrementalSyncRuntime runtime) {
    final vault = FirstSyncController.agentVaultFile(store.filePath);
    // Platform cards are read from the existing verified control; this never toggles anything.
    final reporter = _reporter = CloudProjectionReporter(
      state: () { final snap = store.read(); return (data: snap.data, revision: snap.revision); },
      sink: (method, payload) async {
        final credentials = await AgentCredentials.load(WindowsVault(vault));
        if (credentials == null) throw StateError('agent_not_linked');
        final transport = SupabaseAgentTransport(credentials);
        try { return await transport.reportProjection(method, payload); }
        finally { transport.close(); }
      },
      ownerSink: (kind, payload) async {
        final credentials = await AgentCredentials.load(WindowsVault(vault));
        if (credentials == null) throw StateError('agent_not_linked');
        final transport = SupabaseAgentTransport(credentials);
        try { await transport.reportOwnerProjection(kind, payload); }
        finally { transport.close(); }
      },
      googleSnapshot: () async {
        if (!google.connected) return null;
        final profile = await google.profile();
        final reviews = await google.reviews();
        recordGoogleReviewNotifications(store, asMaps(reviews['reviews']), DateTime.now());
        return {
          'profile': {for (final k in ['title', 'websiteUri', 'phoneNumbers', 'regularHours', 'openInfo']) k: profile[k]},
          'averageRating': reviews['averageRating'], 'totalReviewCount': reviews['totalReviewCount'],
          'reviews': [for (final r in asMaps(reviews['reviews']).take(50))
            {for (final k in ['reviewId', 'starRating', 'comment', 'createTime', 'updateTime', 'reviewReply']) k: r[k]}],
        };
      },
      platformCards: () => platformControl.load(),
      platformSink: (args) async {
        final credentials = await AgentCredentials.load(WindowsVault(vault));
        if (credentials == null) throw StateError('agent_not_linked');
        final transport = SupabaseAgentTransport(credentials);
        try { await transport.reportPlatformState(args); }
        finally { transport.close(); }
      },
    );
    _projectionTimer = Timer.periodic(const Duration(minutes: 2), (_) async {
      if (_projectionBusy || !mounted || !runtime.active) return;
      _projectionBusy = true;
      try { await reporter.push(); } finally { _projectionBusy = false; }
    });
    // Website reservations: pull new requests, send staff decisions.
    _reservationTimer?.cancel();
    _reservationTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (runtime.active) unawaited(_syncWebsiteReservations(vault));
    });
    unawaited(_syncWebsiteReservations(vault));
    // Cloud phones: run their queued commands and show first-sign-in
    // approvals within seconds.
    _cloudPhoneTimer?.cancel();
    _cloudPhoneTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (runtime.active) unawaited(_cloudPhoneTick(vault));
    });
  }

  DateTime? _heardAt;
  /// Yemeksepeti / Migros reviews heard by the restaurant phone, every 20 s.
  Future<void> _loadHeardReviews(SupabaseAgentTransport transport) async {
    final now = DateTime.now();
    if (_heardAt != null && now.difference(_heardAt!) < const Duration(seconds: 20)) return;
    _heardAt = now;
    try { reviewSync.addHeard(await transport.heardReviews()); } catch (e) { debugPrint('Heard reviews: $e'); }
  }

  Future<void> _loadStaffClaims(SupabaseAgentTransport transport) async {
    try { setStaffClaims(await transport.staffClaims()); } catch (e) { debugPrint('Staff claims: $e'); }
  }

  String? _phoneCommandProblem;
  DateTime? _phoneCommandOkAt;

  Future<void> _cloudPhoneTick(File vault) async {
    if (_cloudPhoneBusy || !mounted) return;
    _cloudPhoneBusy = true;
    try {
      final credentials = await AgentCredentials.load(WindowsVault(vault));
      if (credentials == null) return;
      final transport = SupabaseAgentTransport(credentials);
      try {
        final worker = RemoteCommandWorker(store, transport,
            google: google.connected ? (id, comment) async {
              await google.reply(id, comment);
              _reporter?.refreshGoogleSoon();
            } : null);
        await worker.runOnce();
        final err = worker.lastError;
        final stage = worker.failureStage;
        final code = err is AgentTransportException && const {
          'clock_skew', 'authority_mismatch', 'invalid_claim', 'invalid_response',
          'authentication_denied', 'rpc_refused', 'stale_claim', 'conflict',
        }.contains(err.code) ? err.code : 'unknown';
        if (stage != null || err != null) {
          final problem = code == 'clock_skew'
              ? 'clock_skew: Windows tarih/saat ayarını otomatik eşitleyin.'
              : 'Telefon komutları durdu: ${stage ?? 'unknown'} / $code';
          if (_phoneCommandProblem != problem) debugPrint(problem);
          _phoneCommandProblem = problem;
          _phoneCommandOkAt = null;
        } else {
          _phoneCommandProblem = null;
          _phoneCommandOkAt = DateTime.now();
        }
        // After the commands: an order just sent from a phone alerts the others.
        try {
          recordOperationalNotifications(store);
          _windowsNotifications();
          final snap = store.read();
          await _phoneNotices.push(snapshot: (data: snap.data, revision: snap.revision), now: DateTime.now(),
              report: transport.reportNotifications, flush: transport.flushAppPush);
        } catch (e) {
          debugPrint('Phone notifications: $e');
        }
        try {
          final snap = store.read();
          await _phoneLists.push(state: snap.data, revision: snap.revision, now: DateTime.now(),
              report: transport.reportOwnerProjection);
        } catch (e) {
          debugPrint('Phone lists: $e');
        }
        final asked = _profilesAt, clock = DateTime.now();
        if (asked == null || clock.difference(asked) >= const Duration(minutes: 5)) {
          _profilesAt = clock;
          try { setStaffProfiles(await transport.staffProfiles()); } catch (e) { debugPrint('Staff profiles: $e'); }
          await _loadStaffClaims(transport);
        }
        await _loadHeardReviews(transport);
        if (!_linkDialogOpen) {
          final pending = [
            for (final raw in await transport.linkRequests())
              if (DeviceLinkRequest.fromJson(raw) case final r? when !_linkSeen.contains(r.id)) r
          ];
          if (pending.isNotEmpty && mounted) await _askDeviceLink(pending.first, transport);
        }
      } finally {
        transport.close();
      }
    } catch (_) {
      // Offline or not linked: retried on the next tick.
    } finally {
      _cloudPhoneBusy = false;
    }
  }

  late final WindowsAutostart _autostart = WindowsAutostart();
  late final PosUpdater _updater = PosUpdater(
    copyData: (build) => copyBeforeUpdate(store.filePath, build, store.backup),
    busy: () => terminalBusy ? 'Kart ödemesi sürüyor. Bitince yeniden deneyin.'
        : receiptPrinter.busy ? 'Fiş yazdırılıyor. Bitince yeniden deneyin.'
        : backups.running ? 'Yedek alınıyor. Bitince yeniden deneyin.'
        // An open window can hold a half-written order.
        : mounted && Navigator.of(context).canPop() ? 'Açık bir pencere var.' : null,
    automatic: () => (store.read().data['settings'] as Map?)?[autoDownloadKey] != false,
    skipped: () => (store.read().data['settings'] as Map?)?[skippedUpdateKey] as int? ?? 0,
    onSkip: (build) => _edit((s) => (s.putIfAbsent('settings', () => <String, dynamic>{}) as Map)[skippedUpdateKey] = build),
    onLaunch: (build) => _edit((s) => (s.putIfAbsent('settings', () => <String, dynamic>{}) as Map)[updateAttemptKey] =
        {'build': build, 'at': DateTime.now().toIso8601String()}),
    onFound: (r) {
      // The card in the corner is its pop-up inside the POS.
      _updater.show(true);
      _windowsToast(title: 'Yeni sürüm var', open: 'update', tag: 'update', inside: false,
        body: (store.read().data['settings'] as Map?)?[autoDownloadKey] != false
            ? 'Arkada iniyor, çalışmaya devam edebilirsiniz.' : 'Görmek için tıklayın.');
    },
  );

  DateTime _lastTouch = DateTime.now();
  bool _watchingTouch = false, _touchedCard = false;
  void _touched(PointerEvent e) {
    _lastTouch = DateTime.now();
    if (e is! PointerDownEvent) return;
    if (!_touchedCard) _updater.stopCountdown(close: true);
    _touchedCard = false;
  }
  bool _typed(KeyEvent _) {
    _lastTouch = DateTime.now();
    _updater.stopCountdown(close: true);
    return false;
  }

  /// Installs a fetched version when nobody is using the POS.
  void _autoUpdate() {
    if (!mayUpdateNow(updater: _updater, settings: store.read().data['settings'] as Map?, now: DateTime.now(),
        lastTouch: _lastTouch,
        // The menu page can hold a draft.
        screenFree: ModalRoute.of(context)?.isCurrent != false && page != 'qr-menu')) {
      return;
    }
    _updater.startCountdown((build) => _edit((s) =>
        (s.putIfAbsent('settings', () => <String, dynamic>{}) as Map)[autoUpdateTriedKey] = build));
  }

  /// After an update: what is new, once.
  void _welcomeNewBuild() {
    if (posBuild == 0) return;
    final seen = (store.read().data['settings'] as Map?)?[seenBuildKey];
    if (seen == posBuild) return;
    _edit((s) => (s.putIfAbsent('settings', () => <String, dynamic>{}) as Map)[seenBuildKey] = posBuild);
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(showPosNotes(context, updated: true)); });
  }

  final _watch = ServiceWatch();
  final _internet = InternetState();

  /// Late orders ring once each; a table that is open too long only shows.
  void _warnWaiting() {
    final data = store.read().data, items = _watch.fresh(store.read().data, DateTime.now());
    if (items.isEmpty) return;
    final late = items.where((i) => !i.table);
    if (late.isNotEmpty && data['settings']?['soundAlerts'] != false) {
      unawaited(onlineSound.play('Geciken', 2).catchError((Object _) {}));
    }
    for (final i in items) {
      _windowsToast(title: i.table ? '${i.title} uzun süredir açık' : '${i.title} gecikti',
        body: '${durationLabel(i.minutes)}${i.table ? ' açık' : ' bekliyor'}',
        open: i.online ? 'order.platform' : 'order.table', tag: i.key.hashCode.toUnsigned(32).toRadixString(16), urgent: !i.table);
    }
  }

  void _openWatched(WatchItem i) {
    if (i.online) { _switch('online'); return; }
    _showOrder(i.order['id'] as int);
  }

  void _checkAll() {
    Map cfg() => store.read().data['settings'] as Map? ?? const {};
    unawaited(showPosCheck(context, [
      PosCheck('printer', 'Fiş yazıcısı', Icons.print_outlined, open: () => _openSettings('Yazıcı'), () async {
        final name = '${cfg()['printerName'] ?? ''}'.trim();
        final unclear = unclearPrintJobs(store.read().data).length;
        final found = await enumerateWindowsPrinters();
        if (name.isEmpty) return (ok: false, text: 'Yazıcı seçilmedi. Ayarlar’dan seçin.');
        final p = found.where((p) => p.name == name).firstOrNull;
        if (p == null) return (ok: false, text: '$name bulunamadı. Kabloyu ve açık olduğunu kontrol edin.');
        if (p.offline) return (ok: false, text: '$name çevrimdışı. Açık olduğunu ve kabloyu kontrol edin.');
        await windowsPrint('NOHUT FALAFEL · TEST FİŞİ\nTürkçe: ğ ı İ ş ç ö ü\nBu bir sipariş değildir.', name, settings: cfg());
        return unclear > 0 ? (ok: false, text: 'Test fişi gönderildi, ama $unclear eski fişin çıkıp çıkmadığı belli değil')
            : (ok: true, text: '$name · test fişi gönderildi, kağıda bakın');
      }),
      PosCheck('sound', 'Ses', Icons.volume_up_outlined, open: () => _openSettings('Bildirimler'), () async {
        if (cfg()['onlineOrderSound'] == false || cfg()['soundAlerts'] == false) {
          return (ok: false, text: 'Sipariş sesi Ayarlar’da kapalı');
        }
        await onlineSound.play('Trendyol Go', 0);
        return (ok: true, text: 'Sipariş sesi çalındı. Duymadıysanız Windows’un ses düzeyine bakın.');
      }),
      PosCheck('internet', 'İnternet', Icons.language, () async => await _internet.check()
          ? (ok: true, text: 'Bağlantı var') : (ok: false, text: 'İnternet yok. Modemi ve kabloyu kontrol edin.')),
      PosCheck('trendyol', 'Trendyol Go', Icons.delivery_dining_outlined, open: () => _openSettings('Entegrasyonlar'), () async {
        if (!tgo.localTransportAllowed || tgo.credentials?.valid != true) return (ok: null, text: tgo.status);
        await tgo.sync();
        for (var i = 0; tgo.syncing && i < 60; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        return tgo.error.isEmpty ? (ok: true, text: 'Siparişler okunuyor') : (ok: false, text: tgo.error);
      }),
      PosCheck('cloud', 'Bulut ve telefonlar', Icons.cloud_sync_outlined, open: () => _openSettings('Bulut'), () async {
        await _incrementalSync?.tick();
        return _cloudStatus;
      }),
      PosCheck('phone-commands', 'Telefon komutları', Icons.sync_problem, () async {
        if (_phoneCommandProblem case final problem?) return (ok: false, text: problem);
        final at = _phoneCommandOkAt;
        final age = at == null ? null : DateTime.now().difference(at);
        return age != null && !age.isNegative && age < const Duration(seconds: 30)
            ? (ok: true, text: 'Son komut kontrolü başarılı')
            : (ok: null, text: 'Güncel komut kontrolü bekleniyor');
      }),
      PosCheck('backup', 'Yedek', Icons.backup_outlined, open: () => _openSettings('Yedekleme'),
        () async => backupStatus(cfg(), DateTime.now())),
      PosCheck('phones', 'Restoran içi bağlantı', Icons.wifi_tethering, () async => lan.running
          ? (ok: true, text: 'Telefonlar aynı Wi-Fi’dan bağlanabilir') : (ok: false, text: 'Kapalı. Programı kapatıp açın.')),
    ]));
  }

  /// Notifications of Windows itself; a click opens the page of the event.
  late final PosNotices _notices = PosNotices(free: () =>
      mounted && !Navigator.of(context).canPop() && ModalRoute.of(context)?.isCurrent != false);
  late final WindowsToasts _toasts = WindowsToasts(onOpen: _openNotice, onNotice: _notices.add);

  void _openNotice(String category) {
    if (!mounted || Navigator.of(context).canPop()) return; // An open window stays.
    if (category == 'google') { _switch('google'); return; }
    if (category == 'stock') { _openStock(); return; }
    if (category == 'update') { _updater.show(true); return; }
    if (notificationCategories.containsKey(category)) _openNotification(category);
  }

  void _recordNotifications() {
    try {
      ensureOwnerPayrollDefault(store, localAuth.ownerEmployeeIds());
      recordOperationalNotifications(store);
    } catch (e) {
      debugPrint('Notification history: $e');
    }
    _windowsNotifications();
  }

  void _windowsNotifications() {
    if (nohutTestBuild) return;
    unawaited(_toasts.sync(store.read().data));
    final r = _incrementalSync;
    if (r == null) return;
    ({String title, String text})? problem;
    try {
      final s = r.status;
      problem = syncProblem(active: r.active, stopped: s.stopped, pending: s.pending,
        lastError: s.lastError, lastSuccessAt: s.lastSuccessAt);
    } catch (_) { return; }
    // Once per problem, again only after it was solved.
    if (problem != null && problem.title != _toastedProblem) {
      _windowsToast(title: problem.title, body: problem.text, open: 'sync', tag: 'sync', urgent: true, silent: false);
    }
    _toastedProblem = problem?.title;
  }
  String? _toastedProblem;

  void _windowsToast({required String title, String body = '', String open = '', String tag = '',
      bool urgent = false, bool silent = true, bool inside = true}) {
    if (inside) _notices.add(PosNotice(id: tag.isEmpty ? title : tag, title: title, body: body, open: open, urgent: urgent));
    if (nohutTestBuild || !windowsToastsOn(store.read().data)) return;
    unawaited(_toasts.show(title: title, body: body, open: open, tag: tag, urgent: urgent, silent: silent));
  }

  Future<void> _askDeviceLink(DeviceLinkRequest request, SupabaseAgentTransport transport) async {
    _linkDialogOpen = true;
    _linkSeen.add(request.id);
    _windowsToast(title: 'Yeni cihaz onay bekliyor', body: deviceRequestDetails(request),
      open: 'device', tag: 'device-${request.id}', urgent: true, inside: false);
    try {
      if (store.read().data['settings']?['soundAlerts'] != false) queueStaffPhoneOrderSoundTwice();
      final employees = {
        for (final e in asMaps(store.read().data['employees']))
          if (e['active'] == true && e['id'] is int) e['id'] as int: '${e['name']}'
      };
      final choice = await showDialog<DeviceLinkDecision>(
        context: context,
        barrierDismissible: false,
        builder: (_) => DeviceApprovalDialog(request: request, employees: employees),
      );
      if (choice == null) return; // Sonra: asked again after a restart.
      String status;
      String? code;
      try {
        final answer = await transport.decideLinkDetail(request.id,
            approve: choice.approve, role: choice.role, employeeId: choice.employeeId);
        status = '${answer['status']}';
        final c = answer['code'];
        if (c is String && RegExp(r'^[0-9]{6}$').hasMatch(c)) code = c;
      } catch (_) {
        // Owner 2026-12-20: Onayla failed silently and the phone kept
        // waiting. Say so and ask again on the next tick.
        status = 'failed';
      }
      if (!mounted) return;
      if (status == 'approved' && code != null) {
        await showDialog<void>(context: context, barrierDismissible: false,
            builder: (_) => DeviceCodeDialog(username: request.username, code: code!));
        return;
      }
      _notify(switch (status) {
        'approved' => '${request.username} onaylandı. Telefonda giriş birkaç saniye içinde açılır.',
        'rejected' => '${request.username} reddedildi.',
        'employee_already_linked' => 'Bu çalışan başka bir hesaba bağlı. Çalışan seçmeden onaylayın.',
        'username_taken' => '${request.username} adı zaten bir hesapta. Bu isteği reddedin; o kişi kendi PIN’iyle girer.',
        'failed' => 'Cihaz onayı kaydedilemedi. Birkaç saniye sonra tekrar sorulacak.',
        _ => 'Cihaz onayı kaydedilemedi ($status).',
      }, error: status != 'approved' && status != 'rejected');
      if (status == 'employee_already_linked' || status == 'failed' || status == 'username_taken') {
        _linkSeen.remove(request.id);
      }
    } finally {
      _linkDialogOpen = false;
    }
  }

  Future<void> _syncWebsiteReservations(File vault) async {
    if (_reservationBusy || !mounted) return;
    _reservationBusy = true;
    try {
      final credentials = await AgentCredentials.load(WindowsVault(vault));
      if (credentials == null) return;
      final transport = SupabaseAgentTransport(credentials);
      try {
        for (final d in pendingCloudDecisions(store.read().data)) {
          final answer = await transport.reservationInbox(d.payload);
          if (!mounted) return;
          final status = '${answer['status']}';
          _edit((s) => applyCloudDecisionResult(s, d.reservationId, status, now: DateTime.now().toUtc()));
          if (status != 'ok') _notify('Web sitesi rezervasyonu: karar gönderilemedi ($status)', error: true);
        }
        final pulled = await transport.reservationInbox({'action': 'pull'});
        final rows = pulled['rows'];
        // Guests' phones: welcome after Misafir Geldi, thanks after the bill,
        // then every queued notification (answers, reminders).
        for (final e in pendingGuestEvents(store.read().data)) {
          final status = await transport.reservationGuestEvent(e.payload);
          if (!mounted) return;
          if (status == 'ok' || status == 'missing') {
            _edit((s) => markGuestEventSent(s, e.reservationId, '${e.payload['kind']}'));
          }
        }
        try { await transport.flushReservationPush(); } catch (_) {}
        // Restaurant-made bookings → guest page (minimal data), when changed
        // or every 10 min. A failure never blocks the website inbox.
        try {
          final mirror = staffReservationMirror(store.read().data, now: DateTime.now().toUtc());
          final bills = reservationBills(store.read().data, now: DateTime.now().toUtc());
          final sig = jsonEncode([mirror, bills]);
          if (sig != _staffMirrorSent ||
              DateTime.now().difference(_staffMirrorAt) > const Duration(minutes: 10)) {
            if (await transport.staffReservations(mirror, bills: bills) == 'ok') {
              _staffMirrorSent = sig;
              _staffMirrorAt = DateTime.now();
            }
          }
        } catch (_) {}
        if (!mounted || rows is! List) return;
        final known = {
          for (final r in asMaps(store.read().data['reservations']))
            if (r['cloudId'] != null) '${r['cloudId']}'
        };
        final probe = copyJson(store.read().data);
        if (mergeCloudReservations(probe, rows, now: DateTime.now().toUtc()) == 0) return;
        _edit((s) => mergeCloudReservations(s, rows, now: DateTime.now().toUtc()));
        final fresh = [
          for (final r in asMaps(store.read().data['reservations']))
            if (r['cloudId'] != null && !known.contains('${r['cloudId']}')) r
        ];
        if (fresh.isNotEmpty && store.read().data['settings']?['soundAlerts'] != false) {
          queueStaffPhoneOrderSoundTwice();
        }
        for (final r in fresh) {
          _queueEvent(reservationEvent(r));
        }
      } finally {
        transport.close();
      }
    } catch (_) {
      // Offline or not linked: retried on the next tick.
    } finally {
      _reservationBusy = false;
    }
  }

  /// Rolls daily dashboard and report filters over at 00:00 Europe/Istanbul,
  /// without deleting persisted orders, payments, or any unpaid table.
  void _scheduleIstanbulMidnight() {
    _midnightTimer?.cancel();
    final now = DateTime.now().toUtc();
    final midnight = nextIstanbulMidnightUtc(now);
    final delay = midnight.difference(now) + const Duration(milliseconds: 100);
    _midnightTimer = Timer(delay, () {
      if (!mounted) return;
      setState(() {
        businessDay = istanbulDay(DateTime.now());
        // Default order list begins with only the new day's orders.
        // All prior records remain available through the date filters.
        orderFrom = businessDay;
        orderTo = businessDay;
      });
      _scheduleIstanbulMidnight();
    });
  }

  Future<void> _startLan() async {
    await _loadMenu();
    if (mounted && _runsServices) {
      try {
        await lan.start();
      } catch (e) {
        _notify('Yerel sunucu başlatılamadı: $e', error: true);
      }
      if (mounted) qrSync.start();
    }
  }

  Future<void> _loadMenu() async {
    try {
      final text = await rootBundle.loadString('assets/menu.json');
      if (!mounted) return;
      final data = jsonDecode(text) as Map;
      final products = (data['products'] as List).map((item) {
        final p = item as Map;
        return Product(
          id: p['id'] as int,
          name: p['name'] as String,
          category: p['category'] as String,
          price: p['price'] is num ? (p['price'] as num).toDouble() : null,
        );
      }).toList();
      final snap = store.read();
      final next = copyJson(snap.data);
      next.putIfAbsent('localMenu', () => data['products']);
      // Safe first-upgrade fallback: do not show legacy Şambali ID 32
      // before the first website sync. An explicit CMS active:true restores it.
      final rawLocalMenu = next['localMenu'];
      if (rawLocalMenu is List) {
        for (final product in rawLocalMenu.whereType<Map>()) {
          if (product['id'] == 32 && product['active'] == null) {
            product['active'] = false;
          }
        }
      }
      // Keep intentional local 'not for sale' (null) prices intact.
      // The website sync supplies published prices when enabled.
      final printerSettings =
          next.putIfAbsent('settings', () => <String, dynamic>{}) as Map;
      printerSettings['printerModel'] = 'XP-237B';
      final layoutVersion = printerSettings['receiptLayoutVersion'];
      if (layoutVersion is! int || layoutVersion < 2) {
        printerSettings['paperWidthMm'] = 56;
      }
      if (layoutVersion is! int || layoutVersion < 3) {
        // Mevax 57 mm thermal rolls; only the old untouched default moves.
        if (printerSettings['paperWidthMm'] == 56) {
          printerSettings['paperWidthMm'] = 57;
        }
        printerSettings['receiptLayoutVersion'] = 3;
      }
      printerSettings.putIfAbsent('receiptSidePaddingMm', () => 3);
      printerSettings.putIfAbsent('receiptMarginMm', () => 4);
      printerSettings.putIfAbsent('receiptOffsetMm', () => 0);
      printerSettings.putIfAbsent('receiptLogoMm', () => 18);
      printerSettings.putIfAbsent('printableWidthMm', () => 48);
      printerSettings['receiptScale'] = 'actual';
      if ('${printerSettings['printerName'] ?? ''}'.trim().isEmpty) {
        printerSettings['printerName'] = 'XP-237B';
      }
      printerSettings.putIfAbsent('autoPrint', () => false);
      seedPlatformMenu(next, asMaps(next['localMenu']));
      if (_authoritative) {
        store.replace(next, snap.revision);
        receiptPrinter.start();
      }
      if (mounted) setState(() => menu = products);
    } catch (e) {
      _notify('Menü dosyası okunamadı: $e', error: true);
    }
  }

  @override
  void dispose() {
    _midnightTimer?.cancel();
    _marketPriceTimer?.cancel();
    _staffSlipTimer?.cancel();
    if (_watchingTouch) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_touched);
      HardwareKeyboard.instance.removeHandler(_typed);
    }
    _updater.dispose();
    _notices.dispose();
    _internet.dispose();
    _serviceTimer?.cancel();
    _notificationTimer?.cancel();
    _projectionTimer?.cancel();
    _reservationTimer?.cancel();
    _cloudPhoneTimer?.cancel();
    backups.dispose();
    marketApi.close();
    tgo.dispose();
    _reviewPopupTimer?.cancel();
    reviewSync.dispose();
    onlineAlarm.dispose();
    google.dispose();
    qrSync.dispose();
    receiptPrinter.dispose();
    // Never started on an additional PC; disposing would create pairing state.
    if (_authoritative) lan.dispose();
    final runtime = _incrementalSync;
    if (runtime != null) {
      store.removeListener(runtime.notifyCommitted);
      runtime.dispose();
    }
    store.removeListener(_staffActivity);
    store.dispose();
    super.dispose();
  }

  Widget _onlineAlarmBanner() {
    final active = onlineAlarm.pending;
    if (active.isEmpty) return const SizedBox.shrink();
    final severity = onlineAlarm.maxSeverity;
    final bg = severity >= 2
        ? NohutBrand.dangerSoft
        : severity == 1
            ? NohutBrand.warningSoft
            : NohutBrand.fill;
    final ink = severity >= 2
        ? NohutBrand.danger
        : severity == 1
            ? NohutBrand.warning
            : NohutBrand.green;
    final first = active.first;
    final elapsed = first.elapsedSeconds(DateTime.now());
    final sourceNames = active.map((o) => o.platform).toSet().join(' · ');
    return MaterialBanner(
      backgroundColor: bg,
      leading: CircleAvatar(
        backgroundColor: ink,
        child: Icon(severity >= 2 ? Icons.emergency_outlined : Icons.notifications_active,
          color: Colors.white, size: 22),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            severity >= 2
                ? 'ACİL · ${active.length} onay bekleyen online sipariş!'
                : severity == 1
                    ? 'Dikkat · ${active.length} online sipariş bekliyor'
                    : 'Yeni online sipariş · ${active.length} bekliyor',
            style: TextStyle(color: ink, fontWeight: FontWeight.w800),
          ),
          Text(
            '$sourceNames · İlk sipariş #${first.number} · ${elapsed < 0 ? 0 : elapsed} sn',
            style: TextStyle(color: ink, fontSize: 12),
          ),
          if (tgo.error.isNotEmpty)
            const Text(
              'Bağlantı hatası: Son doğrulanmış durum korunuyor. Partner panelini kontrol edin.',
              style: TextStyle(color: NohutBrand.danger, fontSize: 11),
            ),
          if (!onlineAlarm.audioEnabled)
            Text('Ses kapalı · Ayarlar > Bildirimler',
                style: TextStyle(color: ink, fontSize: 11)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() {
            page = 'online';
            onlinePlatform = first.platform;
            _onlineReturns = false;
            _onlineView++;
          }),
          child: const Text('Siparişi Aç'),
        ),
        if (first.platform == 'Trendyol Go')
          TextButton(
            onPressed: () => openExternalPage(
                context, 'https://partner.tgoyemek.com/'),
            child: const Text('Partner Paneli'),
          ),
      ],
    );
  }

  /// New reviews: durable notification already stored by ReviewSyncService.
  /// The popup is non-blocking and waits while a dialog (payment, order
  /// entry, printing) is open.
  void _queueReviewPopups(List<Json> events) {
    _pendingReviewPopups.addAll(events);
    final settings = store.read().data['settings'];
    final sound = settings is! Map || settings['reviewNotificationSound'] != false;
    if (sound) unawaited(onlineSound.play('Trendyol Go', 0).catchError((Object _) {}));
    _showReviewPopups();
  }

  void _showReviewPopups() {
    if (!mounted || _pendingReviewPopups.isEmpty) return;
    final events = List<Json>.from(_pendingReviewPopups);
    _pendingReviewPopups.clear();
    _queueEvent(reviewEvent(events));
  }

  /// Website reservations, online orders and reviews share the centred card
  /// used for orders sent from staff phones; one at a time, never over an
  /// open dialog (see _showNextStaffPopup).
  void _queueEvent(PosEvent event) {
    if (!mounted) return;
    _eventPopupQueue.add(event);
    _scheduleStaffPopup();
  }

  bool _onlineReturns = false;
  void _openReturns() => setState(() {
    page = 'online';
    onlinePlatform = 'Trendyol Go';
    _onlineReturns = true;
    _onlineView++;
  });

  void _openEvent(PosEvent event) {
    switch (event.kind) {
      case 'reservation':
        setState(() => page = 'reservations');
      case 'online':
        setState(() {
          page = 'online';
          onlinePlatform = '${event.payload['platform'] ?? 'Trendyol Go'}';
          _onlineReturns = false;
          _onlineView++;
        });
      case 'return':
        _openReturns();
      case 'review':
        setState(() => page = 'reviews');
      case 'google':
        setState(() => page = 'google');
    }
  }

  void _closeEvent(PosEvent event, bool open) {
    if (event.kind == 'review') {
      final ids = {for (final id in (event.payload['ids'] as List? ?? const [])) '$id'};
      reviewSync.markDelivered(ids, open ? 'shown' : 'later');
    }
    if (open) _openEvent(event);
  }

  void _notify(String message, {bool error = false, NoticeTone? tone, List<String> details = const []}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      noticeBar(message, tone: error ? NoticeTone.danger : tone, details: details),
    );
  }

  bool _edit(void Function(Json state) change) {
    try {
      final snap = store.read();
      final next = copyJson(snap.data);
      change(next);
      final result = store.replace(next, snap.revision);
      if (!result.ok) {
        _notify(
          'Başka cihaz önce kayıt yaptı. Güncel hesap yüklendi; işlemi kontrol edin.',
          error: true,
        );
        return false;
      }
      onlineAlarm.setAudioEnabled(
        store.read().data['settings']?['onlineOrderSound'] != false,
      );
      return true;
    } on FormatException catch (e) {
      _notify(e.message, error: true);
      return false;
    } on ReservationException catch (e) {
      _notify(e.message, error: true);
      return false;
    } catch (e) {
      _notify('İşlem kaydedilemedi: $e', error: true);
      return false;
    }
  }

  void _switch(String next) {
    setState(() {
      if (next == 'payments') {
        next = 'tables';
        localView = 'unpaid';
      }
      if (next == 'reports') next = 'finance';
      if (page == 'staff' && next != 'staff') _staffTab = 'Ekip';
      _productsTab = 'En Çok Satan';
      _financeTab = 'Özet';
      _settingsTab = 'Genel';
      page = next;
      if (next == 'online') {
        onlinePlatform = 'Tümü';
        _onlineReturns = false;
        _onlineView++;
      }
      selectedOrder = null;
      if (next != 'tables') selectedTable = null;
      floorEditing = false;
    });
  }

  void _focusOrder(Json order) {
    setState(() {
      selectedOrder = order['id'] as int;
      selectedTable = order['table'] as int?;
      page = 'tables';
      orderFrom = orderTo = '${order['numberDay'] ?? ''}';
      orderFilter = 'Tümü';
      localView = order['source'] == 'Masa' ? 'plan' : 'pickup';
      orderSearch = orderStatus = orderStaff = '';
    });
    _showOrder(order['id'] as int);
  }

  List<Product> _currentProducts() =>
      productsBySales(store.read().data)
          .where((p) => p['active'] != false)
          .map(
            (p) => Product(
              id: p['id'] as int,
              campaignData: p['campaignId'] != null ? p : null,
              name: p['name'] as String,
              category: p['category'] as String,
              price: (p['price'] as num?)?.toDouble(),
              image: p['image'] as String?,
              descriptionTr: (p['description'] as Map?)?['tr'] as String?,
            ),
          )
          .toList();

  Future<void> _composer({
    int? table,
    int? addToOrder,
    bool pickup = false,
    bool reservation = false,
  }) async {
    menu = _currentProducts();
    if (menu.isEmpty) {
      _notify('Menü yükleniyor veya okunamadı.', error: true);
      return;
    }
    int? created;
    Json? createdReservation;
    bool saveRequest(OrderRequest request) => _edit((data) {
      if (request.source == 'Rezervasyon') {
        // Third order type (owner 2026-12-18): a staff booking with an
        // optional pre-order. Nothing is sold until the guest arrives.
        if (request.lines.isNotEmpty) validateCashierDraft(data, request.lines);
        final r = request.customer;
        final person = asMaps(data['employees'])
            .where((e) => e['id'] == request.staffId && e['active'] == true)
            .firstOrNull;
        if (person == null) {
          throw const FormatException('Rezervasyonu alan personeli seçin.');
        }
        createdReservation = createStaffReservation(
          data,
          localStart: '${r['date']}T${r['time']}',
          party: r['party'] as int,
          tables: (r['tables'] as List).cast<int>(),
          name: '${r['name']}',
          phone: '${r['phone']}',
          source: '${r['source'] ?? 'Telefon'}',
          note: '${r['note'] ?? ''}',
          contact: '${r['contact'] ?? ''}',
          cartLines: request.lines,
          staffId: 'emp-${person['id']}',
          now: DateTime.now().toUtc(),
        );
        return;
      }
      validateCashierDraft(data, request.lines);
      final existing = addToOrder != null
          ? mutableOrder(data, addToOrder)
          : request.source == 'Masa' && request.table != null
              ? activeTable(data, request.table!)
              : null;
      if (addToOrder != null && existing == null) {
        throw const FormatException('Ek sipariş hesabı bulunamadı.');
      }
      if (request.source == 'Masa' && addToOrder == null &&
          existing?['id'] != request.expectedTableOrderId) {
        throw const FormatException(
          'Masa hesabı değişti. Güncel masayı kontrol edip yeniden sipariş açın.',
        );
      }
      if (existing != null) {
        if (existing['source'] != request.source) {
          throw const FormatException('Sipariş türü değişti; yeniden açın.');
        }
        // The first persisted batch owns the order, even for inactive staff.
        final firstBatch = asMaps(existing['batches']).firstOrNull;
        if (firstBatch == null) {
          throw const FormatException('Siparişin ilk personel kaydı bulunamadı.');
        }
        final ownerName = (firstBatch['staff'] ?? 'Kasa (PC)').toString();
        final ownerId = firstBatch['staffId'] is int
            ? firstBatch['staffId'] as int : null;
        addOrderBatch(
          data,
          existing['id'] as int,
          request.lines,
          cashier: ownerName,
          staffId: ownerId,
        );
        created = existing['id'] as int;
        return;
      }
      final person = asMaps(data['employees']).where(
        (entry) =>
            entry['id'] == request.staffId &&
            entry['active'] == true &&
            (entry['name'] ?? '').toString().trim().isNotEmpty,
      ).firstOrNull;
      if (person == null) {
        throw const FormatException(
          'Sipariş için aktif personel seçilmelidir.',
        );
      }
      final personName = person['name'].toString();
      final personId = person['id'] as int;
      final o = newLocalOrder(
        state: data,
        source: request.source,
        table: request.table,
        pickupChannel: request.pickupChannel,
        serviceMode: request.serviceMode,
        productLines: request.lines,
        cashier: personName,
        staffId: personId,
        customer: request.source == 'Gel-Al'
            ? linkedPickupCustomer(data, request.customer)
            : null,
      );
      if (request.source != 'Gel-Al') o['customer'] = request.customer;
      linkSeatedReservation(data, o);
      created = o['id'] as int;
    });
    final request = await showDialog<OrderRequest>(
      context: context,
      builder: (ctx) => _OrderComposer(
        soldOut: soldOutToday(store.read().data),
        onSoldOut: !_authoritative ? null : (context) async {
          final data = store.read().data;
          await showSoldOutToday(context, products: orderingProducts({...data, 'qrCampaigns': const []}),
            selected: soldOutToday(data), change: (id, out) => _edit((s) => setSoldOutToday(s, id, out)));
          return soldOutToday(store.read().data);
        },
        products: menu,
        customers: savedCustomers(store.read().data),
        employees: asMaps(store.read().data['employees'])
            .where((entry) =>
                entry['active'] == true &&
                entry['id'] is int &&
                '${entry['name'] ?? ''}'.trim().isNotEmpty)
            .toList(),
        onSubmit: saveRequest,
        refreshProducts: _currentProducts,
        refreshTables: () => {
          for (var n = 1; n <= 5; n++)
            if (activeTable(store.read().data, n) != null)
              n: activeTable(store.read().data, n)!,
        },
        table: table,
        adding: addToOrder != null,
        originalOrder: addToOrder == null
            ? null : mutableOrder(store.read().data, addToOrder),
        pickupOnly: pickup,
        initialSource: reservation ? 'Rezervasyon' : null,
        tableOrders: {
          for (var n = 1; n <= 5; n++)
            if (activeTable(store.read().data, n) != null)
              n: activeTable(store.read().data, n)!,
        },
      ),
    );
    if (request == null) return;
    if (createdReservation case final r?) {
      _switch('reservations');
      _notify('Rezervasyon ${r['ref']} kaydedildi · ${r['name']} · ${r['party']} kişi.');
      return;
    }
    if (created != null) {
      final saved = mutableOrder(store.read().data, created!)!;
      _focusOrder(saved);
      _notify('Sipariş #${displayOrderNumber(saved)} kaydedildi.');
    }
  }

  void _staffActivity() {
    if (!mounted) return;
    _scheduleMarketPopup();
    final incoming = asMaps(store.read().data['staffNotices'])
        .where((n) => !seenNotices.contains('${n['id']}'))
        .toList();
    if (incoming.isEmpty) return;
    seenNotices.addAll(incoming.map((n) => '${n['id']}'));
    setState(() => latestNotice = incoming.last);

    // All phone order notifications are deduplicated by requestId, just as
    // submitStaffOrder itself is idempotent. Only order creation/addition
    // gets a popup; other staff actions remain silent.
    final orders = incoming
        .where((n) =>
            n['action'] == 'Yeni sipariş' || n['action'] == 'Ek sipariş')
        .toList();
    _staffPopupQueue.addAll(orders);
    if (orders.isNotEmpty &&
        store.read().data['settings']?['soundAlerts'] != false) {
      for (final _ in orders) {
        queueStaffPhoneOrderSoundTwice();
      }
    }
    _scheduleStaffPopup();
  }

  Widget _marketAlertProductImage(Json alert) {
    final watched = trackedMarketProducts(store.read().data)
        .where((p) => p['key'] == alert['key']).toList();
    final product = watched.isEmpty ? <String, dynamic>{} : watched.first;
    final imageUrl = marketImageUrl(alert['customImageUrl']) ??
        marketImageUrl(product['customImageUrl']) ??
        marketImageUrl(alert['imageUrl']) ??
        marketImageUrl(product['imageUrl']);
    return Container(
      width: 61, height: 61,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: NohutBrand.line),
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: imageUrl == null
        ? const Icon(Icons.image_outlined, color: NohutBrand.muted)
        : Image.network(imageUrl, fit: BoxFit.contain,
            cacheWidth: 190,
            errorBuilder: (context, error, stack) =>
                const Icon(Icons.image_outlined,
                  color: NohutBrand.muted)),
    );
  }

  void _scheduleMarketPopup() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showMarketPopup();
    });
  }

  void _showMarketPopup() {
    if (!_runsServices || !mounted || _marketPopupOpen || _staffPopupOpen ||
        orderModalOpen || _staffPopupQueue.isNotEmpty) return;
    final alerts = unreadMarketPriceAlerts(store.read().data)
        .where((a) => !_seenMarketPopupIds.contains(
            (a['id'] ?? '').toString())).toList();
    if (alerts.isEmpty) return;
    for (final alert in alerts) {
      _seenMarketPopupIds.add((alert['id'] ?? '').toString());
    }
    _marketPopupOpen = true;
    final displayed = alerts.take(6).toList();
    showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: NoticeTitle(alerts.length == 1 ? 'Market Fiyat Uyarısı'
            : 'Market Fiyat Uyarıları (${alerts.length})', kicker: 'FİYAT DEĞİŞTİ',
          tone: NoticeTone.warning, icon: Icons.trending_up),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Takip edilen ürünlerde yeni fiyat değişikliği '
                'algılandı.', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              for (final alert in displayed)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: NohutBrand.fill,
                    borderRadius: BorderRadius.circular(12)),
                  child: Row(children: [
                    _marketAlertProductImage(alert),
                    const SizedBox(width: 10),
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((alert['title'] ?? '').toString(),
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13,
                            fontWeight: FontWeight.w800)),
                        Text(
                          (alert['direction'] == 'down' ? '↓ İndirim · ' :
                            '↑ Zam · ') +
                          (alert['depotName'] ?? alert['market'] ?? '').toString(),
                          style: TextStyle(fontSize: 11,
                            color: alert['direction'] == 'down'
                              ? NohutBrand.success
                              : NohutBrand.danger,
                            fontWeight: FontWeight.w800)),
                        Text(
                          ((alert['oldPriceCents'] as num) / 100)
                            .toStringAsFixed(2).replaceAll('.', ',') +
                          ' TL  →  ' +
                          ((alert['newPriceCents'] as num) / 100)
                            .toStringAsFixed(2).replaceAll('.', ',') + ' TL',
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      ],
                    )),
                    const SizedBox(width: 5),
                    TextButton(
                      key: ValueKey('popup-market-read-' +
                        alert['id'].toString()),
                      onPressed: () {
                        _edit((db) => markMarketPriceAlertsRead(
                          db, [alert['id'].toString()]));
                        Navigator.pop(ctx, 'later');
                      },
                      child: const Text('Okundu'),
                    ),
                  ]),
                ),
              if (alerts.length > displayed.length)
                Text('+' + (alerts.length - displayed.length).toString() +
                  ' diğer uyarı Market Fiyat Takibi sayfasında',
                  style: const TextStyle(fontSize: 11)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'later'),
            child: const Text('Sonra')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'view'),
            child: const Text('Uyarıları Gör')),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, 'read'),
            icon: const Icon(Icons.done_all_rounded, size: 18),
            label: const Text('Tümünü Okundu İşaretle')),
        ],
      ),
    ).then((action) {
      _marketPopupOpen = false;
      if (!mounted) return;
      if (action == 'read') {
        _edit((db) => markMarketPriceAlertsRead(db,
          alerts.map((a) => (a['id'] ?? '').toString())));
      } else if (action == 'view') {
        setState(() => page = 'market-prices');
      }
      _scheduleStaffPopup();
    });
  }

  void _scheduleStaffPopup() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showNextStaffPopup();
    });
    // An idle screen draws nothing by itself; without this the pop-up would
    // wait for the next touch.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// A payment, order or other dialog is open: try again shortly.
  void _retryPopup() {
    if (_eventRetry) return;
    _eventRetry = true;
    Future<void>.delayed(const Duration(seconds: 3), () {
      _eventRetry = false;
      if (mounted) _scheduleStaffPopup();
    });
  }

  void _showNextStaffPopup() {
    if (!mounted || _staffPopupOpen) return;
    if (_marketPopupOpen || orderModalOpen) {
      if (_eventPopupQueue.isNotEmpty) _retryPopup();
      return;
    }
    if (_staffPopupQueue.isEmpty) {
      if (_eventPopupQueue.isEmpty) return;
      final route = ModalRoute.of(context);
      if (Navigator.of(context).canPop() || (route != null && !route.isCurrent)) {
        _retryPopup();
        return;
      }
      final event = _eventPopupQueue.removeFirst();
      _staffPopupOpen = true;
      showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => PosEventPopup(
          event: event,
          onOpen: () => Navigator.pop(ctx, true),
          onDismiss: () => Navigator.pop(ctx, false),
        ),
      ).then((open) {
        _staffPopupOpen = false;
        if (!mounted) return;
        _closeEvent(event, open == true);
        _scheduleStaffPopup();
      });
      return;
    }
    final notice = _staffPopupQueue.removeFirst();
    _staffPopupOpen = true;
    final orderId = notice['orderId'];
    showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StaffOrderPopup(
        notice: notice,
        order: orderId is int ? mutableOrder(store.read().data, orderId) : null,
        onOpen: () => Navigator.pop(ctx, true),
        onDismiss: () => Navigator.pop(ctx, false),
      ),
    ).then((open) {
      _staffPopupOpen = false;
      if (!mounted) return;
      if (latestNotice?['id'] == notice['id']) {
        setState(() => latestNotice = null);
      }
      if (open == true && orderId is int) {
        _showOrder(orderId);
      } else {
        _scheduleStaffPopup();
      }
    });
  }

  void _onTable(int table) {
    if (floorEditing) return;
    final order = activeTable(store.read().data, table);
    if (order == null) {
      unawaited(_composer(table: table));
      return;
    }
    setState(() {
      selectedTable = table;
      selectedOrder = order['id'] as int;
    });
    _showOrder(order['id'] as int);
  }

  void _showReservations() => _switch(nohutTestBuild ? 'tables' : 'reservations');

  Widget _reservationsPage(Json db) => SizedBox(
        height: max(620, MediaQuery.sizeOf(context).height - 170),
        child: ReservationsPanel(
          state: db,
          edit: _edit,
          now: DateTime.now().toUtc(),
          onOpenOrder: _showOrder,
          onOnlineRequests: () => openExternalPage(context, 'https://nohutfalafel.github.io/reservasyon/yonetim/'),
          onOpenUrl: (url) => openExternalPage(context, url),
          onNewReservation: _authoritative ? () => _composer(reservation: true) : null,
        ),
      );

  void _showOrder(int id) {
    if (orderModalOpen) return;
    orderModalOpen = true;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: SizedBox(
          width: 1040,
          height: MediaQuery.sizeOf(ctx).height * .9,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Hesap ve Sipariş',
                        style: TextStyle(
                          fontFamily: NohutBrand.headingFont,
                          fontSize: 24,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Kapat',
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: AnimatedBuilder(
                    animation: store,
                    builder: (_, __) {
                      final current = mutableOrder(store.read().data, id);
                      return current == null
                          ? const Text('Sipariş bulunamadı')
                          : _orderDetail(current);
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(() {
      orderModalOpen = false;
      _scheduleStaffPopup();
    });
  }

  Future<void> _moveOrder(Json order) async {
    final values = await askFields(
      context,
      'Masayı Taşı',
      [('Yeni masa', '${order['table']}')],
      choices: {
        0: [for (var i = 1; i <= 5; i++) '$i'],
      },
    );
    if (values != null)
      _edit(
        (s) => moveLocalTable(
          s,
          mutableOrder(s, order['id'] as int)!,
          int.parse(values[0]),
          'Kasa (PC)',
        ),
      );
  }

  void _editProducts(Json order) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ürünleri Düzenle'),
        content: SizedBox(
          width: 560,
          child: AnimatedBuilder(
            animation: store,
            builder: (_, __) {
              final current = mutableOrder(
                store.read().data,
                order['id'] as int,
              );
              if (current == null || current['closed'] == true) {
                return const Text('Hesap artık düzenlenemiyor.');
              }
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final line in checkLines(current))
                      ListTile(
                        title: Text(
                          '${line.line['qty']} × ${line.line['name']}',
                        ),
                        subtitle: Text('${line.line['note'] ?? ''}'),
                        trailing: const Icon(Icons.edit_outlined),
                        onTap: () async {
                          final original = jsonEncode(line.line);
                          final result = await customizeLineDialog(
                            ctx,
                            line.line,
                            description:
                                _currentProducts()
                                    .where(
                                      (p) => p.id == line.line['productId'],
                                    )
                                    .firstOrNull
                                    ?.descriptionTr ??
                                '',
                          );
                          if (result != null)
                            _edit((s) {
                              final target = mutableOrder(
                                s,
                                order['id'] as int,
                              );
                              if (target == null) {
                                throw const FormatException(
                                  'Sipariş artık yok.',
                                );
                              }
                              requireOpen(target);
                              final updated = checkLines(target)
                                  .where((entry) => entry.key == line.key)
                                  .firstOrNull;
                              if (updated == null ||
                                  jsonEncode(updated.line) != original) {
                                throw const FormatException(
                                  'Ürün başka bir cihazda değişti. Güncel satırı tekrar açın.',
                                );
                              }
                              editLocalLine(
                                target,
                                line.key,
                                result['qty'] as int,
                                '${result['note']}',
                                (result['removed'] as List).cast<String>(),
                                'Kasa (PC)',
                                adjustmentCents:
                                    result['adjustmentCents'] as int,
                                components: result['components'],
                              );
                            });
                        },
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Kapat'),
          ),
        ],
      ),
    );
  }

  Future<void> _selectProductsToPay(Json order) async {
    // Product lines are grouped for the kitchen, but their *units* must be
    // selectable individually at the till. Already allocated/paid units do
    // not appear again in the unpaid selector.
    final lines = checkLines(order)
        .where((line) => line.total > allocatedTo(order, line.key))
        .toList();
    if (lines.isEmpty) return;
    final shares = <String, int>{};
    final selected = await showDialog<Map<String, int>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, change) {
          int left(CheckLine line) => line.total - allocatedTo(order, line.key);
          int unit(CheckLine line) => cents(line.line['price']);
          String qtyLabel(int amount, int price) {
            if (price <= 0) return '0';
            final qty = amount / price;
            return qty == qty.truncateToDouble()
                ? qty.toInt().toString()
                : qty.toStringAsFixed(2).replaceAll('.', ',');
          }
          final total = shares.values.fold<int>(0, (a, b) => a + b);
          return AlertDialog(
            title: const Text('Ürün seçerek öde'),
            content: SizedBox(
              width: 500,
              child: ListView(
                shrinkWrap: true,
                children: [
                  Text(
                    'Ödenmemiş tutar: ${formatTry(orderDueCents(order))}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 8),
                  const Text('Her + işareti yalnızca 1 adet seçer.'),
                  const SizedBox(height: 8),
                  for (final line in lines) ...[
                    Builder(builder: (context) {
                      final available = left(line);
                      final price = unit(line);
                      final chosen = shares[line.key] ?? 0;
                      return Column(
                        children: [
                          CheckboxListTile(
                            key: ValueKey('product-pay-${line.key}'),
                            value: chosen > 0,
                            controlAffinity: ListTileControlAffinity.leading,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${line.line['name']}'),
                            subtitle: Text(
                              'Kalan ${qtyLabel(available, price)} adet · '
                              '${formatTry(available)}',
                            ),
                            onChanged: price <= 0
                                ? null
                                : (value) => change(() {
                                    if (value == true) {
                                      shares[line.key] = min(price, available);
                                    } else {
                                      shares.remove(line.key);
                                    }
                                  }),
                          ),
                          if (chosen > 0)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 0, 8, 10),
                              child: Row(children: [
                                IconButton.outlined(
                                  tooltip: '1 adet azalt',
                                  icon: const Icon(Icons.remove),
                                  onPressed: () => change(() {
                                    if (chosen <= price) {
                                      shares.remove(line.key);
                                    } else {
                                      shares[line.key] = chosen - price;
                                    }
                                  }),
                                ),
                                Expanded(
                                  child: Text(
                                    'Seçilen: ${qtyLabel(chosen, price)} adet',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                                IconButton.filledTonal(
                                  tooltip: '1 adet ekle',
                                  icon: const Icon(Icons.add),
                                  onPressed: chosen >= available
                                      ? null
                                      : () => change(() {
                                          shares[line.key] =
                                              min(available, chosen + price);
                                        }),
                                ),
                              ]),
                            ),
                          const Divider(height: 10),
                        ],
                      );
                    }),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Vazgeç'),
              ),
              FilledButton(
                onPressed: total == 0 || total > orderDueCents(order)
                    ? null
                    : () => Navigator.pop(
                        dialogContext,
                        Map<String, int>.of(shares),
                      ),
                child: Text('Seçilenleri Öde · ${formatTry(total)}'),
              ),
            ],
          );
        },
      ),
    );
    if (selected != null && mounted) await _pay(order, productShares: selected);
  }

  /// İndirim % on the bill (anyone who takes payment, reason required).
  Future<void> _discount(Json order) async {
    final current = orderDiscountPercent(order);
    final result = await showDialog<(int, String, Set<String>)>(
      context: context,
      builder: (ctx) => DiscountDialog(
        lines: checkLines(order),
        grossCents: orderGrossCents(order),
        initialPercent: current,
        initialReason: '${(order['discount'] as Map?)?['reason'] ?? ''}',
      ),
    );
    if (result == null || !mounted) return;
    final ok = _edit((data) {
      final target = mutableOrder(data, order['id'] as int) ?? (throw const FormatException('Sipariş bulunamadı'));
      result.$3.isEmpty ? applyOrderDiscount(target, result.$1, result.$2, by: 'Kasa (PC)')
          : applyProductDiscount(target, result.$3, result.$1, result.$2, by: 'Kasa (PC)');
    });
    if (ok) _notify(result.$1 == 0 ? 'İndirim kaldırıldı' : 'İndirim %${result.$1} uygulandı');
  }

  Future<void> _pay(
    Json order, {
    int? guestId,
    String? guestName,
    int? maximumCents,
    Map<String, int>? productShares,
  }) async {
    if (order['source'] != 'Masa' && order['source'] != 'Gel-Al') return;
    final due =
        productShares?.values.fold<int>(0, (sum, value) => sum + value) ??
        maximumCents ??
        orderDueCents(order);
    final paymentSnapshot = jsonEncode(order);
    if (due <= 0) {
      _notify('Bu hesapta kalan ödeme bulunmuyor.', tone: NoticeTone.info);
      return;
    }
    final paidDay = ValueNotifier<String?>(null);
    final result = await showDialog<(int, String, int?, int?)>(
      context: context,
      builder: (ctx) => PaymentEntryDialog(
        dueCents: due,
        paidDay: paidDay, firstDay: earliestPaymentDay(order),
        fixedAmount: productShares != null,
        orderNumber: displayOrderNumber(order),
        guestName: guestName ?? '',
      ),
    );
    if (!mounted) return;
    if (result == null) return;
    final (amountCents, methodName, receivedCents, mixedReceived) = result;
    final confirmed = await confirmAction(
      context,
      'Ödemeyi Onayla',
      [
        'Sipariş: #${displayOrderNumber(order)}${order['table'] == null ? '' : ' · Masa ${order['table']}'}',
        if ((guestName ?? '').isNotEmpty) 'Kişi: $guestName',
        'Tutar: ${formatTry(amountCents)}',
        'Yöntem: $methodName',
        if (paidDay.value != null) 'Ödeme günü: ${_dayTr(paidDay.value!)}',
        if (methodName == 'Karışık') ...[
          'Nakit: ${formatTry(receivedCents!)}',
          'Kart: ${formatTry(amountCents - receivedCents)}',
          'Terminalde kart tahsilatını doğrulayın.',
        ] else if (receivedCents == null)
          'Banka terminalinde başarılı tahsilatı doğrulayın. Bu kayıt banka işlemi başlatmaz.'
        else ...[
          'Alınan: ${formatTry(receivedCents)}',
          'Para üstü: ${formatTry(receivedCents - amountCents)}',
        ],
      ].join('\n'),
      items: guestId == null && productShares == null ? orderItemLines(order) : const [],
      confirm: methodName == 'Karışık'
          ? 'Nakit ve Kart Onaylandı · Kaydet'
          : methodName == 'Kart'
          ? 'Terminalde Onaylandı · Kaydet'
          : 'Nakdi Aldım · Kaydet',
    );
    if (!confirmed || !mounted) return;
    String? receipt;
    final ok = _edit((data) {
      final target = mutableOrder(data, order['id'] as int);
      if (target == null) throw const FormatException('Sipariş bulunamadı');
      if (guestId != null && amountCents > (maximumCents ?? 0)) {
        throw const FormatException('Kişi bakiyesi aşıldı');
      }
      if (jsonEncode(target) != paymentSnapshot) {
        throw const FormatException('Hesap değişti. Ödemeyi tekrar açın.');
      }
      final before = (target['payments'] as List).length;
      if (productShares != null) {
        receipt = recordProductPayment(
          target,
          productShares,
          amountCents,
          methodName,
          cashCents: methodName == 'Karışık' ? receivedCents : null,
          receivedCents: methodName == 'Karışık'
              ? mixedReceived
              : receivedCents,
        );
      } else if (methodName == 'Karışık') {
        recordMixedPayment(
          target,
          amountCents,
          receivedCents!,
          guestId: guestId,
          receivedCents: mixedReceived,
        );
      } else
        recordPayment(
          target,
          amountCents,
          methodName,
          receivedCents: receivedCents,
          guestId: guestId,
        );
      if (paidDay.value != null) backdatePayments(target, before, paidDay.value!);
      finishPickupIfSettled(target);
      if (guestId != null) {
        final payments = target['payments'] as List;
        final latest = payments.last as Map;
        latest['guestCheckId'] = guestId;
        latest['guestName'] = guestName;
      }
    });
    if (ok) {
      final saved = mutableOrder(store.read().data, order['id'] as int);
      _notify('Ödeme kaydedildi · ${formatTry(amountCents)}', details: [
        'Sipariş #${displayOrderNumber(order)}${order['table'] == null ? '' : ' · Masa ${order['table']}'} · $methodName',
        if (saved != null) orderDueCents(saved) > 0
          ? 'Kalan ${formatTry(orderDueCents(saved))}' : 'Hesap tamamen ödendi',
      ]);
      if (!mounted) return;
      await _offerReceipt(order['id'] as int, receipt: receipt);
    }
  }

  /// "Nakit" of Şu Anki Siparişler (owner 2026-12-23): the whole rest in
  /// cash after one question, without the payment window.
  Future<void> _payCash(Json order) async {
    final due = orderDueCents(order), id = order['id'] as int, seen = jsonEncode(order);
    if (due <= 0) return;
    final where = 'Sipariş #${displayOrderNumber(order)}${order['table'] == null ? '' : ' · Masa ${order['table']}'}';
    if (!await confirmAction(context, '${formatTry(due)} nakit alındı mı?', '$where\nHesabın tamamı nakit olarak kaydedilir.',
        items: orderItemLines(order), confirm: 'Nakdi Aldım · Kaydet') || !mounted) return;
    final ok = _edit((data) {
      final target = mutableOrder(data, id);
      if (target == null) throw const FormatException('Sipariş bulunamadı');
      if (jsonEncode(target) != seen) throw const FormatException('Hesap değişti. Yeniden deneyin.');
      recordPayment(target, due, 'Nakit', receivedCents: due);
      finishPickupIfSettled(target);
    });
    if (!ok || !mounted) return;
    _notify('Ödeme kaydedildi · ${formatTry(due)}', details: ['$where · Nakit', 'Hesap tamamen ödendi']);
    await _offerReceipt(id);
  }

  static String _dayTr(String day) => '${day.substring(8)}.${day.substring(5, 7)}.${day.substring(0, 4)}';

  Future<void> _payOpenAccount(List<Json> selectedOrders) async {
    final ids = selectedOrders.map((o) => o['id'] as int).toList();
    if (ids.length < 2 || ids.toSet().length != ids.length) {
      _notify('En az iki farklı Gel-Al siparişi seçin.', error: true);
      return;
    }
    final live = store.read().data;
    final originals = <int, String>{};
    var total = 0;
    String? account;
    for (final id in ids) {
      final order = mutableOrder(live, id);
      if (order == null || order['source'] != 'Gel-Al' ||
          order['closed'] == true || order['cancelled'] == true ||
          orderDueCents(order) <= 0) {
        _notify('Açık hesap değişti. Listeyi yeniden kontrol edin.', error: true);
        return;
      }
      final key = pickupAccountKey(order, live);
      if (account != null && account != key) {
        _notify('Farklı müşterilerin hesapları birleştirilemez.', error: true);
        return;
      }
      account = key;
      originals[id] = jsonEncode(order);
      total += orderDueCents(order);
    }
    final paidDay = ValueNotifier<String?>(null);
    // The newest order decides: no order may be paid before it existed.
    final firstDay = selectedOrders.map(earliestPaymentDay).reduce((a, b) => a.compareTo(b) > 0 ? a : b);
    final result = await showDialog<(int, String, int?, int?)>(
      context: context,
      builder: (ctx) => PaymentEntryDialog(
        dueCents: total,
        paidDay: paidDay, firstDay: firstDay,
        fixedAmount: true,
        orderNumber: 'TOPLU GEL-AL',
        guestName: ids.length.toString() + ' sipariş',
      ),
    );
    if (!mounted || result == null) return;
    final (amount, method, cashPartOrReceived, mixedReceived) = result;
    if (amount != total) {
      _notify('Hesap toplamı değişti. Tekrar deneyin.', error: true);
      return;
    }
    final cash = method == 'Nakit'
        ? amount
        : method == 'Karışık' ? cashPartOrReceived : 0;
    final received = method == 'Nakit'
        ? cashPartOrReceived
        : method == 'Karışık' ? mixedReceived : null;
    final confirmed = await confirmAction(
      context,
      'Toplu Ödemeyi Onayla',
      ids.length.toString() + ' Gel-Al siparişi\nToplam: ' +
      formatTry(amount) + '\nYöntem: ' + method +
      (paidDay.value == null ? '' : '\nÖdeme günü: ' + _dayTr(paidDay.value!)) +
      (method == 'Karışık'
        ? '\nNakit: ' + formatTry(cash!) +
          '\nKart: ' + formatTry(amount - cash)
        : '') +
      '\nKart tahsilatını banka terminalinde ayrıca doğrulayın. '
      'Bu işlem kart terminaline ödeme göndermez.',
      items: [for (final o in selectedOrders)
        '#${displayOrderNumber(o)} · ${formatTry(orderDueCents(o))}'],
      confirm: method == 'Nakit'
          ? 'Nakdi Aldım · Kaydet'
          : 'Terminalde Onaylandı · Kaydet',
    );
    if (!confirmed || !mounted) return;
    String? combinedReceipt;
    final operationId = 'gel-al-' +
        DateTime.now().toUtc().microsecondsSinceEpoch.toString();
    final ok = _edit((data) {
      for (final id in ids) {
        final current = mutableOrder(data, id);
        if (current == null || jsonEncode(current) != originals[id]) {
          throw const FormatException(
            'Hesap işlem sırasında değişti. Ödeme kaydedilmedi.');
        }
      }
      combinedReceipt = recordCombinedPickupPayment(
        data,
        orderIds: ids,
        amountCents: amount,
        method: method,
        cashCents: cash,
        receivedCents: received,
        transactionId: operationId,
        paidDay: paidDay.value,
      );
    });
    if (!ok || !mounted) return;
    _notify('Toplu Gel-Al ödemesi kaydedildi · ' + formatTry(amount));
    await _offerReceipt(ids.first, receipt: combinedReceipt);
  }

  /// Customer-facing NON-fiscal bill preview available before payment.
  /// Unlike queuePaymentReceipt, it never writes a print job or a payment.
  Future<void> _printBillBeforePayment(Json order) async {
    if (isPlatform(order) ||
        !['Masa', 'Gel-Al'].contains(order['source'])) return;
    final state = store.read().data, settings = state['settings'] as Map?;
    final slip = await askSlip(context, title: 'Ödeme Öncesi Hesap Fişi · #${displayOrderNumber(order)}',
      note: 'Bu belge sadece hesap özetidir. Ödeme almaz, siparişi kapatmaz, mali fiş yerine geçmez.',
      text: billText(order), state: state, confirm: 'Ön Fiş Yazdır');
    if (slip == null || !mounted) return;
    try {
      await windowsPrint(slip, '${settings?['printerName'] ?? ''}'.trim(), settings: settings);
      _notify('Hesap özeti yazıcıya gönderildi. Ödeme kaydedilmedi.');
    } catch (e) {
      _notify('Ön fiş yazdırılamadı: $e', error: true);
    }
  }

  /// Açık Hesaplar › Tümünün Fişini Yazdır: one NON-fiscal slip with every
  /// unpaid order of the customer (different days included). Prints only.
  Future<void> _printAccountStatement(PickupAccount account) async {
    final state = store.read().data, settings = state['settings'] as Map?;
    final slip = await askSlip(context, title: 'Toplu Hesap Fişi · ${account.name}',
      note: '${account.orders.length} ödenmemiş sipariş tek fişte. '
        'Ödeme almaz, siparişleri kapatmaz, mali fiş yerine geçmez.',
      text: accountStatementText(account), state: state, confirmKey: const ValueKey('account-print-confirm'));
    if (slip == null || !mounted) return;
    try {
      await windowsPrint(slip, '${settings?['printerName'] ?? ''}'.trim(), settings: settings);
      _notify('Toplu hesap fişi yazıcıya gönderildi. Ödeme kaydedilmedi.');
    } catch (e) {
      _notify('Toplu hesap fişi yazdırılamadı: $e', error: true);
    }
  }

  Future<void> _offerReceipt(int orderId, {String? receipt}) async {
    if (!mounted) return;
    final language = await askPaymentSlip(context);
    if (language != null)
      _edit(
        (data) => queuePaymentReceipt(
          data,
          mutableOrder(data, orderId)!,
          requestId: 'pc_${DateTime.now().microsecondsSinceEpoch}',
          receipt: receipt,
          language: language == ReceiptLanguage.tr ? null : language.name,
        ),
      );
  }

  void _closeTable(Json order) {
    if (_edit((data) {
      final target = mutableOrder(data, order['id'] as int);
      if (target == null) throw const FormatException('Sipariş bulunamadı');
      closeLocalTable(target);
    })) {
      setState(() {
        selectedTable = null;
        selectedOrder = null;
      });
      _notify('Masa kapatıldı ve boşaltıldı.');
    }
  }

  void _equalSplit(Json order, int people) {
    _edit(
      (data) => splitEqually(mutableOrder(data, order['id'] as int)!, people),
    );
  }

  @override
  Widget build(BuildContext context) => widget.requirePin
      ? WindowsPinGate(lock: windowsPin, child: _desk(context))
      : _desk(context);

  late final WindowsPinLock windowsPin = WindowsPinLock(localAuth);

  Widget _desk(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([store, lan, tgo, onlineAlarm]),
    builder: (ctx, _) {
      final data = store.read().data;
      final width = MediaQuery.sizeOf(context).width;
      final condensed = width < 1050;
      return Scaffold(
        drawer: condensed ? Drawer(child: _sidebar(false)) : null,
        floatingActionButton: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          PosNoticeStack(notices: _notices, onOpen: _openNotice),
          PosUpdateCard(updater: _updater, onTouch: () => _touchedCard = true),
        ]),
        body: Row(
          children: [
            if (!condensed) SizedBox(width: 248, child: _sidebar(false)),
            Expanded(
              child: Column(
                children: [
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(colors: [Colors.white, Color(0xffF4F8F2)]),
                      border: Border(bottom: BorderSide(color: NohutBrand.line)),
                      boxShadow: [BoxShadow(color: Color(0x08123B2D), blurRadius: 12)],
                    ),
                    // Grows with the Windows text size.
                    height: MediaQuery.textScalerOf(context).scale(80).clamp(80, 160),
                    padding: const EdgeInsets.symmetric(horizontal: 27),
                    child: Row(
                      children: [
                        if (condensed)
                          Builder(
                            builder: (ctx) => IconButton(
                              tooltip: 'Menüyü aç',
                              onPressed: () => Scaffold.of(ctx).openDrawer(),
                              icon: const Icon(Icons.menu),
                            ),
                          ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Text(
                                'NOHUT FALAFEL / YÖNETİCİ',
                                style: TextStyle(
                                  color: NohutBrand.muted,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.3,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                sections.firstWhere((s) => s.$1 == page).$3,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontFamily: NohutBrand.headingFont,
                                  color: NohutBrand.green,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            ],
                          ),
                        ),
                        PosUpdateChip(updater: _updater),
                        InternetChip(internet: _internet, runtime: _incrementalSync,
                          onDetails: () => _openSettings('Bulut')),
                        IconButton(
                          key: const ValueKey('pos-news'),
                          tooltip: 'Yenilikler: programa ne eklendi',
                          onPressed: () => unawaited(showPosNotes(context)),
                          icon: const Icon(Icons.auto_awesome_outlined, color: NohutBrand.green),
                        ),
                        IconButton(
                          tooltip: 'Hızlı geçiş',
                          onPressed: _findSection,
                          icon: const Icon(Icons.manage_search_outlined, color: NohutBrand.green),
                        ),
                        NotificationBell(store: store, onOpen: _openNotification,
                          onChanged: () { if (mounted) setState(() {}); },
                          alert: SyncAlert(runtime: _incrementalSync, startupFailed: _incrementalStartupFailed,
                            onDetails: () { Navigator.of(context).pop(); _openSettings('Bulut'); })),
                        const SizedBox(width: 8),
                        Icon(
                          lan.running ? Icons.wifi_tethering : Icons.wifi_off,
                          color: lan.running ? emerald : NohutBrand.warning,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          lan.running ? 'Personel bağlı' : 'Bağlantı kapalı',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: lan.running ? emerald : NohutBrand.warning,
                          ),
                        ),
                        const SizedBox(width: 14),
                        const CircleAvatar(
                          backgroundColor: dark,
                          child: Text(
                            'PC',
                            style: TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onlineAlarm.hasPending) _onlineAlarmBanner(),
                  if (_low.isNotEmpty && !_lowHidden && page != 'products') Padding(
                    padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                    child: NohutNote([for (final i in _low.take(6)) '${i.name}: ${stockAmount(i.left, i.unit)}'].join(' · '),
                      key: const ValueKey('low-stock-note'), title: _low.length == 1 ? 'Malzeme azaldı' : '${_low.length} malzeme azaldı',
                      tone: NoticeTone.warning, actions: [
                        TextButton(onPressed: () => setState(() => _lowHidden = true), child: const Text('Gizle')),
                        FilledButton(onPressed: _openStock, child: const Text('Stoku Aç')),
                      ])),
                  ServiceWatchBanner(items: _watch.visible(data, DateTime.now()),
                    onOpen: _openWatched,
                    onHide: (i) => setState(() => _watch.hide(i)),
                    onDelivered: (i) {
                      if (_edit((s) => markPickupDelivered(mutableOrder(s, i.order['id'] as int)!))) {
                        _notify('${i.title}: Teslim Edildi');
                      }
                    }),
                  if (latestNotice != null)
                    MaterialBanner(
                      backgroundColor: NohutBrand.successSoft,
                      contentTextStyle: const TextStyle(color: NohutBrand.green, fontWeight: FontWeight.w700),
                      content: Text(
                        '${latestNotice!['staff']} · ${latestNotice!['action']} · ${latestNotice!['table'] == null ? 'Gel-Al' : 'Masa ${latestNotice!['table']}'}',
                      ),
                      leading: StaffFace('${latestNotice!['staff'] ?? ''}', size: 40, gap: 0),
                      actions: [
                        TextButton(
                          onPressed: () =>
                              _showOrder(latestNotice!['orderId'] as int),
                          child: const Text('Siparişi Aç'),
                        ),
                        TextButton(
                          onPressed: () => setState(() => latestNotice = null),
                          child: const Text('Tamam'),
                        ),
                      ],
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      // Each section opens at its top.
                      key: ValueKey('page-scroll-$page'),
                      padding: EdgeInsets.symmetric(
                        horizontal: width < 800 ? 12 : 26,
                        vertical: 22,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1500),
                        child: _page(data),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Future<void> _findSection() async {
    String normalize(String s) => s.replaceAll('İ', 'i').toLowerCase()
        .replaceAll('ı', 'i').replaceAll('ş', 's').replaceAll('ğ', 'g')
        .replaceAll('ü', 'u').replaceAll('ö', 'o').replaceAll('ç', 'c');
    var query = '';
    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) {
        final matches = sections.where((item) =>
            normalize(item.$3).contains(query)).toList();
        return AlertDialog(
          title: const Text('Hızlı geçiş'),
          content: SizedBox(width: 440, height: 420, child: Column(children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Sayfa ara', prefixIcon: Icon(Icons.search)),
              onChanged: (text) => refresh(() => query = normalize(text.trim())),
              onSubmitted: (_) {
                if (matches.isNotEmpty) Navigator.pop(ctx, matches.first.$1);
              },
            ),
            const SizedBox(height: 12),
            Expanded(child: matches.isEmpty
              ? const Center(child: Text('Eşleşen sayfa yok'))
              : ListView(children: [
                  for (final item in matches) ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    selected: page == item.$1,
                    selectedTileColor: NohutBrand.fill,
                    leading: Icon(item.$2), title: Text(item.$3),
                    trailing: Icon(page == item.$1 ? Icons.check : Icons.arrow_forward_ios, size: 16),
                    onTap: () => Navigator.pop(ctx, item.$1),
                  ),
                ])),
          ])),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Kapat'))],
        );
      }),
    );
    if (mounted && selected != null && selected != page) _switch(selected);
  }

  Widget _sidebar(bool condensed) => Material(
    color: dark,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: const BoxDecoration(
                  color: NohutBrand.cream,
                  shape: BoxShape.circle,
                ),
                child: Image.asset(
                  'assets/brand/nohut-logo.webp',
                  width: 46,
                  height: 46,
                  semanticLabel: 'Nohut Falafel',
                ),
              ),
              if (!condensed) ...[
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Nohut Falafel',
                        style: TextStyle(
                          fontFamily: NohutBrand.headingFont,
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'İŞLETME PANELİ',
                        style: TextStyle(
                          color: Color(0xffb4cebc),
                          fontSize: 9,
                          letterSpacing: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            // Every section stays in sight, also on a low screen.
            final each = (box.maxHeight / sections.length).clamp(37.0, 52.0), gap = each < 46 ? 1.0 : 4.0;
            return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            children: [
              for (final item in sections)
                Padding(
                  padding: EdgeInsets.only(bottom: gap),
                  child: Tooltip(
                    message: item.$3,
                    child: ListTile(
                      key: ValueKey('navigation-${item.$1}'),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: condensed ? 15 : 12,
                      ),
                      dense: true,
                      minTileHeight: each - gap,
                      minVerticalPadding: 4,
                      hoverColor: const Color(0x223EB879),
                      minLeadingWidth: 24,
                      horizontalTitleGap: 12,
                      trailing: page == item.$1 && !condensed
                          ? const Icon(Icons.chevron_right, size: 16, color: NohutBrand.gold)
                          : null,
                      leading: Icon(
                        item.$2,
                        color: page == item.$1
                            ? const Color(0xffF5D69B)
                            : const Color(0xffbfd4c4),
                      ),
                      title: condensed
                          ? null
                          : Text(
                              item.$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: page == item.$1
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                fontSize: 13,
                              ),
                            ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      tileColor: page == item.$1
                          ? const Color(0xff225E46)
                          : Colors.transparent,
                      onTap: () {
                        if (MediaQuery.sizeOf(context).width < 1050) {
                          Navigator.of(context).pop();
                        }
                        _switch(item.$1);
                      },
                    ),
                  ),
                ),
            ],
          ); }),
        ),
        if (!condensed && MediaQuery.sizeOf(context).height >= 800)
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 24),
            child: Text(
              'Nohut Falafel · Afiyet olsun',
              style: TextStyle(
                color: Color(0xffa4c4af),
                fontSize: 10,
                height: 1.5,
              ),
            ),
          ),
      ],
    ),
  );

  Widget _page(Json db) {
    switch (page) {
      case 'tables':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NohutBar(
              leading: LedgerTabs(
                keyPrefix: 'tables-tab-',
                tabs: const ['Masa Planı', 'Liste', 'Gel-Al', 'Ödeme Bekleyen'],
                icons: const {
                  'Masa Planı': Icons.grid_view_outlined, 'Liste': Icons.list_alt_outlined,
                  'Gel-Al': Icons.shopping_bag_outlined, 'Ödeme Bekleyen': Icons.payments_outlined,
                },
                selected: const {'plan': 'Masa Planı', 'list': 'Liste', 'pickup': 'Gel-Al',
                  'unpaid': 'Ödeme Bekleyen'}[localView]!,
                onSelect: (name) => setState(() {
                  localView = const {'Masa Planı': 'plan', 'Liste': 'list', 'Gel-Al': 'pickup',
                    'Ödeme Bekleyen': 'unpaid'}[name]!;
                  orderFilter = 'Tümü';
                }),
              ),
              actions: [
                    if (!nohutTestBuild && _authoritative)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.event_seat_outlined),
                        label: const Text('Rezervasyonlar'),
                        onPressed: _showReservations,
                      ),
                    if (nohutTestBuild && _authoritative)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.event_seat_outlined),
                        label: const Text('Rezervasyonlar'),
                        onPressed: () => showDialog<void>(
                          context: context,
                          barrierDismissible: false,
                          builder: (_) => ReservationPilot(
                            positionsFromJson(db['floorPositions']),
                          ),
                        ),
                      ),
                    if (_authoritative && (localView == 'list' || localView == 'pickup'))
                      OutlinedButton.icon(
                        icon: const Icon(Icons.history_outlined),
                        label: const Text('Geçmiş Sipariş Ekle'),
                        onPressed: () async {
                          final day = await historyDialog(context, _edit, initialDay: orderFrom);
                          if (mounted && day != null) setState(() {
                            localView = 'list';
                            orderFrom = orderTo = day;
                            orderFilter = 'Tümü';
                            orderSearch = orderStatus = orderStaff = '';
                          });
                        },
                      ),
                    if (localView == 'plan' && !floorEditing)
                      OutlinedButton.icon(
                        onPressed: () => setState(() {
                          floorEditing = true;
                          draftFloor = {...positionsFromJson(db['floorPositions'])};
                        }),
                        icon: const Icon(Icons.open_with),
                        label: const Text('Yerleşimi Düzenle'),
                      ),
              ],
              primary: FilledButton.icon(
                onPressed: () => localView == 'plan' ? _composer() : _composer(pickup: localView == 'pickup'),
                icon: const Icon(Icons.add),
                label: Text(localView == 'plan' ? 'Masa Siparişi' : 'Sipariş Al'),
              ),
            ),
            const SizedBox(height: 16),
            if (localView == 'plan')
              _tables(db)
            else if (localView == 'unpaid')
              _payments(db)
            else
              _orders(db),
          ],
        );
      case 'online':
        return _online(db);
      case 'platform':
        return PlatformManagementPage(control: platformControl);
      case 'google':
        return GoogleBusinessPanel(google: google);
      case 'reviews':
        return FeedbackPanel(
          orders: tgoOrders(db),
          integration: tgo,
          reviewSync: reviewSync,
          onOpenGoogle: () => setState(() => page = 'google'),
        );
      case 'qr-menu':
        return QrMenuManagement(state:db,edit:_edit,store:store,sync:qrSync);
      case 'open-accounts':
        return OpenAccountsPanel(
          state: db,
          onOpenOrder: _focusOrder,
          onPayOrder: (order) => unawaited(_pay(order)),
          onPayAccount: (orders) => unawaited(_payOpenAccount(orders)),
          onPrintAccount: (account) => unawaited(_printAccountStatement(account)),
          onRename: !_authoritative ? null : (key, name, phone) {
            if (_edit((state) => renamePickupAccount(state, key, name: name, phone: phone))) {
              _notify('Müşteri adı güncellendi · $name');
            }
          },
          onCorrectDate: !_authoritative ? null : (id, before, date, reason) {
            if (_edit((state) => correctPickupAccountDate(state,
                orderId: id, expectedDate: before, date: date, reason: reason))) {
              _notify('Hesap tarihi güncellendi.');
            }
          },
          onLinkCustomer: (orderId, customerId, newName, phone) {
            _edit((state) => linkLegacyPickupOrder(
              state,
              orderId: orderId,
              existingCustomerId: customerId,
              newCustomerName: newName,
              newCustomerPhone: phone,
            ));
          },
        );
      case 'all-orders':
        return OrderLedgerPage(state: db,
          onDeleteOrder: _authoritative ? (id) => _deleteOrder(id, closeOrderModal: false) : null);
      case 'finance':
        return FinancePanel(
          key: ValueKey('finance-$_financeTab'), initialTab: _financeTab,
          state: db, edit: _edit, onlineWarning: _onlineDataWarning,
          onOpenPayroll: () => _openStaff('Maaşlar'),
          onOpenMarketTracking: () => setState(() => page = 'market-prices'));
      case 'reservations':
        return _reservationsPage(db);
      case 'market-prices':
        return MarketPriceTracking(state: db, edit: _edit, store: store, api: marketApi);
      case 'staff':
        return _staff(db);
      case 'products':
        return ProductsSection(key: ValueKey('products-$_productsTab'), initialTab: _productsTab, state: db, edit: _edit);
      case 'settings':
        return _settings(db);
      default:
        return _dashboard(db);
    }
  }

  Widget _sectionTitle(String title, String description, {Widget? action}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 17),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 22,
                      fontFamily: NohutBrand.headingFont,
                      fontWeight: FontWeight.w900,
                      color: dark,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    description,
                    style: const TextStyle(
                      fontSize: 12,
                      color: NohutBrand.muted,
                    ),
                  ),
                ],
              ),
            ),
            ?action,
          ],
        ),
      );

  String? get _onlineDataWarning {
    if (tgo.credentials?.valid != true) {
      return 'Trendyol Go API henüz bağlı değil. Yemeksepeti ve Migros '
          'Yemek canlı sipariş entegrasyonları da etkin değil.';
    }
    if (tgo.error.isNotEmpty) {
      return 'Trendyol Go son eşitlemesi başarısız: ${tgo.error}. '
          'Geçmiş dönemlerde 0 ₺, veri eksikliği anlamına gelebilir.';
    }
    final last = DateTime.tryParse(tgo.lastSync);
    if (last == null ||
        DateTime.now().toUtc().difference(last.toUtc()) >
            const Duration(minutes: 5)) {
      return 'Trendyol Go son doğrulanmış eşitlemesi güncel değil. '
          'Online satışlar eksik olabilir.';
    }
    return 'Yemeksepeti ve Migros Yemek canlı sipariş API bağlantıları '
        'henüz etkin değil. Bu platformlarda 0 ₺, doğrulanmış sıfır satış demek değildir.';
  }

  Future<void> _staffQr() async {
    if (!lan.available) await lan.discover();
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (_) => StaffQrDialog(
      auth: localAuth, employees: asMaps(store.read().data['employees']),
      url: lan.staffUrl, ready: lan.running && lan.available,
      onOpenAccounts: () => _openStaff('Hesaplar & Yetkiler')));
    if (mounted) setState(() {});
  }

  Widget _dashboard(Json db) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      NohutBar(kicker: turkishLongDate(businessDay), title: 'Bugün',
        primary: FilledButton.icon(
          onPressed: () => _composer(),
          icon: const Icon(Icons.add),
          label: const Text('Sipariş Al'),
        ),
      ),
      const SizedBox(height: 14),
      SyncAlert(runtime: _incrementalSync, startupFailed: _incrementalStartupFailed,
        onDetails: () => _openSettings('Bulut')),
      // Owner 2026-12-22: the three platforms and the staff QR on top.
      PlatformQuickPanel(control: platformControl, onOpenPage: () => _switch('platform'),
        extra: PlatformQuickButton(
          buttonKey: const ValueKey('open-staff-qr'),
          icon: Icons.qr_code_2, color: NohutBrand.green,
          title: 'Personel QR', subtitle: 'Restoran sitesi · PIN',
          onPressed: _staffQr)),
      const SizedBox(height: 12),
      TgoReturnAlert(state: db, now: DateTime.now(), onOpen: _openReturns),
      // Owner 2026-12-23: the orders that are open now, above the figures.
      LiveOrdersPanel(
        orders: currentOrders(db, businessDay), now: DateTime.now(),
        onOpen: (o) => _showOrder(o['id'] as int),
        onAdd: (o) => unawaited(_composer(table: o['table'] as int?, addToOrder: o['id'] as int)),
        onPay: (o) => unawaited(_pay(o)),
        onCash: (o) => unawaited(_payCash(o)),
        onDeliver: (o) {
          if (_edit((s) => markPickupDelivered(mutableOrder(s, o['id'] as int)!))) {
            _notify('${o['source'] == 'Masa' ? 'Masa ${o['table']}' : 'Gel-Al'}: Teslim Edildi');
          }
        },
        onClose: _closeTable,
        onOnline: () => _switch('online'),
        onAll: () => _switch('tables'),
      ),
      const SizedBox(height: 12),
      OverviewPanel(
        read: () => store.read().data,
        state: db,
        businessDay: businessDay,
        onlineWarning: _onlineDataWarning,
        onNavigate: _switch,
        onEdit: _edit,
      ),
      const SizedBox(height: 12),
      StaffPerformanceChart(state: db, day: businessDay, compact: true),
    ],
  );

  Widget _tables(Json db) {
    final order = selectedOrder == null
        ? null
        : asMaps(db['orders'])
              .where((o) => o['id'] == selectedOrder)
              .firstOrNull;
    return MasalarBoard(
      state: db,
      now: DateTime.now(),
      positions: floorEditing
          ? draftFloor
          : positionsFromJson(db['floorPositions']),
      editing: floorEditing,
      selectedTable: selectedTable,
      selectedOrder: order,
      onTable: _onTable,
      onOpenOrder: (o) => _showOrder(o['id'] as int),
      onPrintBill: _printBillBeforePayment,
      onResetLayout: () => setState(() => draftFloor = {...floorDefaults}),
      onCancelLayout: () => setState(() => floorEditing = false),
      onSaveLayout: () {
        if (!validFloorPlacement(draftFloor)) {
          _notify('Masalar çakışamaz ve kapı açık kalmalı.', error: true);
          return;
        }
        final done = _edit(
          (data) => data['floorPositions'] = positionsToJson(draftFloor),
        );
        if (done) setState(() => floorEditing = false);
      },
      onMove: (n, delta) => setState(() {
        final r = draftFloor[n]!;
        final left = (r.left + delta.dx).clamp(0.0, 1.0 - r.width).toDouble();
        final top = (r.top + delta.dy).clamp(0.0, 1.0 - r.height).toDouble();
        final next = {
          ...draftFloor,
          n: Rect.fromLTWH(left, top, r.width, r.height),
        };
        if (validFloorPlacement(next)) draftFloor = next;
      }),
    );
  }


  Widget _qtyButton(String key, IconData icon, String tip, VoidCallback onTap) =>
      IconButton.outlined(
        key: ValueKey(key), tooltip: tip, onPressed: onTap, iconSize: 21,
        style: IconButton.styleFrom(fixedSize: const Size(44, 44),
          minimumSize: const Size(44, 44), padding: EdgeInsets.zero,
          foregroundColor: NohutBrand.green,
          side: const BorderSide(color: NohutBrand.line)),
        icon: Icon(icon));

  /// − / + on a product of the open bill. It counts from the saved amount, so
  /// quick taps add up; note, price and removed items stay as they are.
  Future<void> _stepLine(int id, String key, int by) async {
    CheckLine? current(Json? order) => order == null ? null
        : checkLines(order).where((l) => l.key == key).firstOrNull;
    final shown = current(mutableOrder(store.read().data, id));
    if (shown == null) return;
    if ((shown.line['qty'] as int) + by <= 0) {
      if (!await askNotice(context, 'Ürün silinsin mi?',
          '${shown.line['name']} bu hesaptan çıkarılır.',
          confirm: 'Sil', tone: NoticeTone.danger, kicker: 'ÜRÜNÜ SİL',
          confirmKey: const ValueKey('line-delete-confirm')) || !mounted) return;
    }
    _edit((s) {
      final order = mutableOrder(s, id), line = current(order)?.line;
      if (order == null || line == null) {
        throw const FormatException('Ürün artık bu hesapta yok.');
      }
      final next = (line['qty'] as int) + by;
      // Someone may have changed it while the question was open.
      if (next <= 0 && line['qty'] != shown.line['qty']) {
        throw const FormatException('Ürün başka bir cihazda değişti. Yeniden deneyin.');
      }
      editLocalLine(order, key, next, '${line['note'] ?? ''}',
        (line['removed'] as List? ?? const []).cast<String>(), 'Kasa (PC)');
    });
  }

  Widget _orderDetail(Json o) {
    final id = o['id'] as int;
    final closed = o['closed'] == true;
    final local = o['source'] == 'Masa' || o['source'] == 'Gel-Al';
    final total = orderTotalCents(o), paid = orderPaidCents(o);
    final due = orderDueCents(o);
    final split = asMaps(o['guestChecks']);
    final customerName = o['customer'] is Map
        ? '${(o['customer'] as Map)['name'] ?? ''}'.trim() : '';
    final title = o['table'] != null
        ? 'Masa ${o['table']}'
        : '${o['source']}${customerName.isEmpty ? '' : ' · $customerName'}';
    final statusText = closed
        ? 'Kapalı'
        : o['deliveredAt'] != null
            ? 'Teslim Edildi'
            : 'Açık';
    const border = NohutBrand.line;
    // No fill by default: the dialog is white, and ListTiles inside need
    // their Material ancestor to stay visible.
    BoxDecoration panel([Color? color]) => BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: border),
    );

    Widget wide(Widget button) => SizedBox(width: double.infinity, child: button);

    final editable = local && !closed;
    final items = Container(
      padding: const EdgeInsets.all(16),
      decoration: panel(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Text('Ürünler', style: TextStyle(
              fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(width: 8),
            Text('${itemCount(o)} adet', style: const TextStyle(
              color: NohutBrand.muted, fontSize: 12.5)),
          ]),
          const SizedBox(height: 8),
          for (final CheckLine(:key, :line) in checkLines(o))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: editable
                    ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                children: [
                  // Owner 2026-12-23: the amount changes here, one tap each.
                  if (editable) ...[
                    _qtyButton('line-minus-$key',
                      line['qty'] == 1 ? Icons.delete_outline : Icons.remove,
                      line['qty'] == 1 ? 'Ürünü sil' : 'Azalt',
                      () => _stepLine(id, key, -1)),
                    SizedBox(width: 40, child: Text('${line['qty']}',
                      key: ValueKey('line-qty-$key'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 18,
                        fontWeight: FontWeight.w900, color: NohutBrand.green))),
                    _qtyButton('line-plus-$key', Icons.add, 'Artır',
                      () => _stepLine(id, key, 1)),
                  ] else Container(
                    width: 34,
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    decoration: BoxDecoration(
                      color: NohutBrand.fill,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text('${line['qty']}×',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800,
                        color: NohutBrand.green)),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${line['name'] ?? line['productKey'] ?? 'Ürün'}',
                          style: const TextStyle(fontWeight: FontWeight.w600,
                            fontSize: 14.5),
                        ),
                        if ('${line['note'] ?? ''}'.isNotEmpty)
                          Text('Not: ${line['note']}', style: const TextStyle(
                            fontSize: 12.5, color: NohutBrand.warning)),
                        for (final c in asMaps(line['components']))
                          Text('› ${[c['name'], campaignComponentDetails(c)].where((x) => '$x'.isNotEmpty).join(' · ')}',
                            style: const TextStyle(fontSize: 12.5, color: NohutBrand.muted)),
                        if ((line['removed'] as List? ?? []).isNotEmpty)
                          Text(
                            'Çıkar: ${(line['removed'] as List).join(', ')}',
                            style: const TextStyle(fontSize: 12.5,
                              color: NohutBrand.muted),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    formatTry(
                      cents(line['price']) *
                          ((line['qty'] as num?)?.toInt() ?? 0),
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          if (split.isNotEmpty) ...[
            const Divider(height: 24),
            const Text(
              'Kişi Hesapları',
              style: TextStyle(fontFamily: NohutBrand.headingFont, fontSize: 17, color: NohutBrand.green),
            ),
            for (final guest in split)
              Builder(
                builder: (context) {
                  final allocated = asMaps(guest['allocations'])
                      .fold<int>(0, (sum, a) => sum + (a['cents'] as int));
                  final rest = guestBalance(
                    o,
                    guest['id'] as int,
                  ).clamp(0, allocated).toInt();
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: NohutBrand.fill,
                      child: Icon(rest > 0 ? Icons.person_outline : Icons.check,
                        size: 18, color: NohutBrand.green),
                    ),
                    title: Text(
                      '${guest['name'] ?? 'Kişi'} · ${formatTry(allocated)}',
                    ),
                    subtitle: Text('Kalan ${formatTry(rest)}'),
                    trailing: rest > 0 && !closed
                        ? FilledButton(
                            onPressed: () => _pay(
                              o,
                              guestId: guest['id'] as int,
                              guestName: '${guest['name']}',
                              maximumCents: rest,
                            ),
                            child: const Text('Öde'),
                          )
                        : const Icon(Icons.check_circle, color: emerald),
                  );
                },
              ),
          ],
        ],
      ),
    );

    final discount = orderDiscountPercent(o);
    final canSplitByProduct = due > 0 && discount == 0 &&
        checkLines(o).any((line) => line.total > allocatedTo(o, line.key));
    final payment = Container(
      padding: const EdgeInsets.all(16),
      decoration: panel(NohutBrand.fill),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('KALAN', style: TextStyle(fontSize: 11.5,
            letterSpacing: 1.1, fontWeight: FontWeight.w800,
            color: NohutBrand.muted)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(formatTry(due), style: TextStyle(
              fontSize: 34, fontWeight: FontWeight.w900,
              color: due > 0 ? NohutBrand.ink : NohutBrand.paid)),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: total <= 0 ? 0 : (paid / total).clamp(0, 1).toDouble(),
              minHeight: 7,
              color: NohutBrand.success,
              backgroundColor: NohutBrand.line,
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: Text('Toplam: ${formatTry(total)}',
              style: const TextStyle(fontWeight: FontWeight.w700))),
            Text('Alınan: ${formatTry(paid)}',
              style: const TextStyle(color: NohutBrand.muted)),
          ]),
          if (discount > 0) ...[
            const SizedBox(height: 4),
            Text(
              'İndirim %$discount · ${formatTry(-orderDiscountCents(o))} · ${(o['discount'] as Map)['reason']} '
              '(${(o['discount'] as Map)['by']}) · Ara toplam ${formatTry(orderGrossCents(o))}',
              key: const ValueKey('order-discount-line'),
              style: const TextStyle(color: NohutBrand.warning, fontWeight: FontWeight.w600),
            ),
          ],
          if (o['terminalPending'] != null) ...[
            const SizedBox(height: 12),
            const Text(
              'Terminal sonucu bekleniyor. Yeniden ödeme başlatmayın.',
              style: TextStyle(color: NohutBrand.danger,
                fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            OutlinedButton(
              onPressed: !inpos.gateway.ready || terminalBusy
                  ? null
                  : () async {
                      terminalBusy = true;
                      try {
                        final reply = await inpos.reconcile(
                          '${o['terminalPending']}',
                        );
                        if (mounted) {
                          _notify('inPOS: ${reply.status.name}');
                          if (reply.status == TerminalStatus.approved)
                            await _offerReceipt(id);
                        }
                      } catch (e) {
                        if (mounted) _notify('$e', error: true);
                      } finally {
                        terminalBusy = false;
                      }
                    },
              child: const Text('Terminal Sonucunu Sorgula'),
            ),
          ],
          if (!closed && local) ...[
            const SizedBox(height: 14),
            if (split.isEmpty && due > 0)
              wide(FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  textStyle: const TextStyle(fontFamily: NohutBrand.bodyFont,
                    fontSize: 16, fontWeight: FontWeight.w800),
                ),
                onPressed: () => _pay(o),
                icon: const Icon(Icons.payments),
                label: const Text('Nakit / Kart'),
              )),
            // Owner 2026-12-22: Teslim Edildi next to payment, on every open slip.
            if (o['deliveredAt'] == null && o['serviceStatus'] != 'Teslim Edildi') ...[
              if (split.isEmpty && due > 0) const SizedBox(height: 8),
              wide(OutlinedButton.icon(
                key: const ValueKey('order-delivered'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                  side: const BorderSide(color: NohutBrand.success, width: 1.4),
                  foregroundColor: NohutBrand.success,
                ),
                onPressed: () {
                  if (_edit((s) => markPickupDelivered(mutableOrder(s, id)!))) {
                    _notify('$title: Teslim Edildi');
                  }
                },
                icon: const Icon(Icons.done),
                label: const Text('Teslim Edildi'),
              )),
              const SizedBox(height: 8),
            ],
            if (o['source'] == 'Masa' && due == 0)
              wide(FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  backgroundColor: NohutBrand.paid,
                ),
                onPressed: () => _closeTable(o),
                icon: const Icon(Icons.done_all),
                label: const Text('Masayı Kapat'),
              )),
            if (canSplitByProduct || (split.isEmpty && paid == 0 && discount == 0))
              const SizedBox(height: 8),
            Row(children: [
              if (canSplitByProduct)
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10)),
                    onPressed: () => _selectProductsToPay(o),
                    icon: const Icon(Icons.checklist, size: 18),
                    label: const Text('Ürün seçerek öde',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              if (canSplitByProduct && split.isEmpty && paid == 0 && discount == 0)
                const SizedBox(width: 8),
              if (split.isEmpty && paid == 0 && discount == 0)
                Expanded(
                  child: PopupMenuButton<int>(
                    tooltip: 'Hesabı eşit böl',
                    onSelected: (n) => _equalSplit(o, n),
                    itemBuilder: (context) => [
                      for (final n in [2, 3, 4, 5, 6, 7, 8, 9, 10])
                        PopupMenuItem(
                          value: n,
                          child: Text('$n kişiye eşit böl'),
                        ),
                    ],
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: NohutBrand.line),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.call_split, size: 18, color: NohutBrand.green),
                          SizedBox(width: 6),
                          Flexible(child: Text('Hesabı Eşit Böl',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: NohutBrand.green,
                              fontWeight: FontWeight.w600))),
                        ],
                      ),
                    ),
                  ),
                ),
            ]),
            const Divider(height: 26),
            const Text('Diğer İşlemler', style: TextStyle(fontSize: 12,
              fontWeight: FontWeight.w800, color: NohutBrand.muted)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (split.isEmpty && paid == 0 && due > 0 || discount > 0 && paid == 0)
                  OutlinedButton.icon(
                    key: const ValueKey('order-discount'),
                    onPressed: () => _discount(o),
                    icon: const Icon(Icons.percent, size: 18),
                    label: Text(discount > 0 ? 'İndirim %$discount' : 'İndirim %'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _editProducts(o),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Ürünleri Düzenle'),
                ),
                if (o['source'] == 'Masa')
                  OutlinedButton.icon(
                    onPressed: () => _moveOrder(o),
                    icon: const Icon(Icons.swap_horiz, size: 18),
                    label: const Text('Masayı Taşı'),
                  ),
              ],
            ),
          ],
          if (closed) ...[
            const SizedBox(height: 12),
            if (_authoritative && canRedateSale(o) && !protectedSale(store.read().data, id))
              OutlinedButton.icon(
                icon: const Icon(Icons.edit_calendar_outlined),
                label: const Text('Sipariş Tarihini Değiştir'),
                onPressed: () async {
                  final day = await changeSaleDate(context, o, _edit);
                  if (!mounted || day == null) return;
                  setState(() {
                    orderFrom = orderTo = day;
                    orderSearch = '';
                  });
                  _notify('Sipariş tarihi güncellendi · $day');
                },
              ),
            if (_authoritative && local && canCorrectSale(o) &&
                !protectedSale(store.read().data, id) &&
                DateTime.tryParse('${o['createdAt']}') != null &&
                istanbulDay(DateTime.parse('${o['createdAt']}')).compareTo(businessDay) < 0)
              OutlinedButton.icon(
                onPressed: () => historyDialog(context, _edit, original: o, initialDay: businessDay),
                icon: const Icon(Icons.edit_calendar_outlined),
                label: const Text('Siparişi Düzelt'),
              ),
            const Text(
              'Bu hesap kapalı. Ek ürün ve yeni ödeme eklenemez.',
              style: TextStyle(color: NohutBrand.success),
            ),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (local && !closed)
          ReservationLinkBar(state: store.read().data, order: o, edit: _edit, now: DateTime.now().toUtc()),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: panel(),
          child: Row(
            children: [
              Container(
                width: 46, height: 46,
                decoration: BoxDecoration(
                  color: NohutBrand.warningSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(o['source'] == 'Masa'
                    ? Icons.table_restaurant_outlined
                    : Icons.shopping_bag_outlined,
                  color: NohutBrand.warning),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(title, maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 20,
                            fontWeight: FontWeight.w900)),
                      ),
                      const SizedBox(width: 8),
                      StatusPill(closed
                          ? localStatusStyle(o)
                          : statusText == 'Teslim Edildi'
                              ? ('Teslim Edildi', NohutBrand.green,
                                  NohutBrand.line)
                              : localStatusStyle(o)),
                    ]),
                    const SizedBox(height: 2),
                    Text(
                      'Sipariş #${displayOrderNumber(o)} · ${o['source']}${o['table'] == null ? '' : ' · Masa ${o['table']}'}',
                      style: const TextStyle(color: NohutBrand.muted,
                        fontSize: 12.5),
                    ),
                    Row(children: [
                      StaffFace(orderOwnerName(o), size: 24),
                      Expanded(child: Text(
                      '${o['numberDay'] ?? ''} · $statusText · '
                      '${istanbulStamp(o['createdAt']).substring(11)} açıldı'
                      '${closed ? '' : ' · ${durationLabel(openMinutes(o, DateTime.now()))}'}'
                      ' · ${orderOwnerName(o)}',
                      style: const TextStyle(color: NohutBrand.muted,
                        fontSize: 12),
                    ))]),
                  ],
                ),
              ),
              if (local)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: OutlinedButton.icon(
                    key: ValueKey('prepay-print-$id'),
                    onPressed: () => _printBillBeforePayment(o),
                    icon: const Icon(Icons.print_outlined),
                    label: const Text('Ön Fiş Yazdır'),
                  ),
                ),
              if (!closed && local)
                FilledButton.tonalIcon(
                  onPressed: () =>
                      _composer(table: o['table'] as int?, addToOrder: id),
                  icon: const Icon(Icons.add),
                  label: const Text('Ek Sipariş'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 760) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [payment, const SizedBox(height: 12), items],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: items),
              const SizedBox(width: 12),
              SizedBox(width: 340, child: payment),
            ],
          );
        }),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: panel(),
          child: OrderOperations(
            printSettings: store.read().data['settings'] as Map?,
            state: store.read().data,
            order: o,
            edit: _edit,
            printerName:
                '${store.read().data['settings']?['printerName'] ?? ''}',
          ),
        ),
        if (!isPlatform(o)) ...[
          const SizedBox(height: 12),
          OrderDangerZone(
            order: o,
            onCancel: () => _cancelOrder(o),
            onDelete: () => _deleteOrder(id),
          ),
        ],
      ],
    );
  }

  Future<void> _cancelOrder(Json o) async {
    final v = await askFields(context, 'Siparişi İptal Et', [('Neden', '')],
        validate: (v) => v[0].trim().isEmpty ? 'İptal nedeni gerekli' : null);
    if (v == null || !mounted) return;
    _edit((s) => cancelLocalOrder(s, o['id'] as int, v[0]));
  }

  Future<void> _deleteOrder(int id, {bool closeOrderModal = true}) async {
    if (!_authoritative) return;
    final snapshot = store.read();
    final o = mutableOrder(snapshot.data, id);
    if (o == null || isPlatform(o)) {
      _notify('Yerel sipariş bulunamadı.', error: true);
      return;
    }
    final total = orderTotalCents(o), paid = orderPaidCents(o);
    final v = await askFields(
      context,
      'Siparişi sil (arşive taşı)',
      [('Silme nedeni', '')],
      validate: (v) => v[0].trim().isEmpty
          ? 'Silme nedeni gerekli' : v[0].trim().length > 500 ? 'Neden çok uzun' : null,
    );
    if (v == null || !mounted) return;
    if (await confirmAction(
      context,
      'Sipariş silinsin mi?',
      'Sipariş: #${displayOrderNumber(o)}${o['table'] == null ? '' : ' · Masa ${o['table']}'}\n'
          'Toplam: ${formatTry(total)}\nTahsilat: ${formatTry(paid)}\nNeden: ${v[0].trim()}\n'
          'Sipariş, ciro, Nakit/Kart tahsilatları ve ürün adetleri raporlardan çıkar. '
          'Bu işlem gerçek bir ödemenin iadesi değildir. Tüm kayıt '
          '(ürünler, ödemeler, fişler) kimin, ne zaman ve neden sildiği ile '
          'birlikte arşivde saklanır. Son günlük numara yeniden kullanılabilir.',
      confirm: 'Sil (Arşive Taşı)',
      tone: NoticeTone.warning,
      items: orderItemLines(o),
    )) {
      try {
        store.deleteOrder(
          id,
          snapshot.revision,
          'delete_${DateTime.now().microsecondsSinceEpoch}',
          reason: v[0],
        );
        if (mounted) {
          if (closeOrderModal) Navigator.of(context).pop();
          _notify('Sipariş silindi; raporlar güncellendi.');
        }
      } catch (e) {
        _notify('$e', error: true);
      }
    }
  }

  Widget _orders(Json db) {
    final all = asMaps(db['orders']).reversed
        .where(
          (o) =>
              !isPlatform(o) &&
              (localView != 'pickup' || o['source'] == 'Gel-Al'),
        )
        .toList();
    final filtered = all.where((o) {
      final date =
          DateTime.tryParse('${o['createdAt']}')
              ?.toUtc()
              .add(const Duration(hours: 3))
              .toIso8601String()
              .substring(0, 10) ??
          '';
      final text =
          '${o['id']} ${displayOrderNumber(o)} ${o['numberDay'] ?? ''} ${o['table'] ?? ''} ${o['customer']} ${activeLines(o).map((l) => l['name']).join(' ')}'
              .toLowerCase();
      final staff = asMaps(o['batches'])
          .map((b) => b['staff'])
          .join(' ')
          .toLowerCase();
      return (orderFilter == 'Tümü' || o['source'] == orderFilter) &&
          text.contains(orderSearch.toLowerCase()) &&
          staff.contains(orderStaff.toLowerCase()) &&
          (orderStatus.isEmpty ||
              orderStatus == 'Kapalı' && o['closed'] == true ||
              orderStatus == 'İptal' && o['cancelled'] == true ||
              orderStatus == 'Kalan' && orderDueCents(o) > 0 ||
              orderStatus == 'Ödendi' &&
                  orderDueCents(o) == 0 &&
                  o['cancelled'] != true ||
              o['source'] == 'Gel-Al' &&
                  orderStatus == 'Teslim Edildi' &&
                  o['deliveredAt'] != null) &&
          (orderFrom.isEmpty || date.compareTo(orderFrom) >= 0) &&
          (orderTo.isEmpty || date.compareTo(orderTo) <= 0);
    }).toList();
    final remoteFiltered = tgoOrders(db).where((o) {
      if (localView == 'pickup') return false;
      final day = '${o['numberDay'] ?? ''}';
      final search =
          '${o['orderNumber']} ${displayOrderNumber(o)} ${o['customerNote']} ${o['lines']}'
              .toLowerCase();
      return (orderFilter == 'Tümü' || orderFilter == 'Trendyol Go') &&
          (orderStaff.isEmpty) &&
          search.contains(orderSearch.toLowerCase()) &&
          (orderFrom.isEmpty || day.compareTo(orderFrom) >= 0) &&
          (orderTo.isEmpty || day.compareTo(orderTo) <= 0) &&
          (orderStatus.isEmpty || o['status'] == orderStatus);
    }).toList();
    final combined = <Json>[...filtered, ...remoteFiltered]
      ..sort((a, b) {
        final day = '${b['numberDay'] ?? ''}'.compareTo(
          '${a['numberDay'] ?? ''}',
        );
        if (day != 0) return day;
        return (b['dailyNumber'] as int? ?? 0).compareTo(
          a['dailyNumber'] as int? ?? 0,
        );
      });
    bool isRemote(Json order) => order['source'] == 'Trendyol Go';
    int total(Json order) => isRemote(order)
        ? order['totalCents'] as int? ?? 0
        : orderTotalCents(order);
    String remaining(Json order) =>
        isRemote(order) ? '—' : formatTry(orderDueCents(order));
    void openOrder(Json order) {
      if (isRemote(order)) {
        _showTrendyolOrders();
      } else {
        _showOrder(order['id'] as int);
      }
    }

    String clock(Json order) {
      final at = DateTime.tryParse('${order['createdAt']}');
      if (at == null) return '${order['created'] ?? ''}';
      final local = istanbulStamp(order['createdAt']);
      return local.startsWith(businessDay) ? local.substring(11) : local;
    }
    (String, Color, Color) statusOf(Json o) =>
        isRemote(o) ? tgoStatusStyle('${o['status'] ?? ''}') : localStatusStyle(o);
    String itemsOf(Json o) => isRemote(o)
        ? asMaps(o['lines']).map((l) => '${l['qty']}× ${l['name']}').join(', ')
        : itemsSummary(o, limit: 4);
    IconData iconOf(Json o) => switch ('${o['source']}') {
      'Masa' => Icons.table_restaurant_outlined,
      'Gel-Al' => Icons.shopping_bag_outlined,
      _ => Icons.delivery_dining_outlined,
    };
    final sumTotal = combined.fold<int>(0, (n, o) => n + total(o));
    final sumDue = combined.where((o) => !isRemote(o))
        .fold<int>(0, (n, o) => n + orderDueCents(o));
    const muted = TextStyle(color: NohutBrand.muted, fontSize: 12);

    Widget chip(String label, bool selected, VoidCallback onTap) =>
        NohutChip(label: label, selected: selected, onTap: onTap);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NohutFilters(
          rows: [
            ('Ara', [
              SizedBox(width: 380, child: TextField(
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: 'Sipariş, masa, müşteri veya ürün ara',
                  prefixIcon: Icon(Icons.search, size: 20),
                ),
                onChanged: (v) => setState(() => orderSearch = v),
              )),
            ]),
            ('Durum', [
              for (final status in [
                '', 'Kalan', 'Ödendi',
                if (localView == 'pickup') 'Teslim Edildi',
                'Kapalı',
              ])
                chip(status.isEmpty ? 'Tümü' : status, orderStatus == status,
                  () => setState(() => orderStatus = status)),
            ]),
            ('Kaynak', [
              for (final filter in [
                'Tümü', 'Masa', 'Gel-Al',
                if (localView != 'pickup') 'Trendyol Go',
              ])
                chip(filter == 'Tümü' ? 'Tüm kaynaklar' : filter,
                  orderFilter == filter,
                  () => setState(() {
                    orderFilter = filter;
                    selectedOrder = null;
                  })),
            ]),
          ],
          footer:
              Row(
                children: [
                  Expanded(
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: '${combined.length} kayıt',
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                      TextSpan(text: ' · Toplam ${formatTry(sumTotal)}'
                        ' · Kalan ${formatTry(sumDue)}'
                        '${orderFrom.isEmpty && orderTo.isEmpty ? ' · Tüm tarihler' : ' · $orderFrom – $orderTo'}',
                        style: const TextStyle(color: NohutBrand.muted)),
                    ])),
                  ),
                  if (orderFrom.isNotEmpty || orderTo.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => setState(() {
                        orderFrom = ''; orderTo = '';
                      }),
                      icon: const Icon(Icons.event_available_outlined, size: 17),
                      label: const Text('Tüm Tarihler'),
                    ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.tune, size: 17),
                    onPressed: () async {
                      final v = await askFields(context, 'Sipariş Filtreleri', [
                        ('Sipariş / masa / müşteri / ürün ara', orderSearch),
                        (
                          'Durum: boş / Kalan / Ödendi / Kapalı / İptal / Hazır / Hazırlanıyor / Teslim Edildi',
                          orderStatus,
                        ),
                        ('Siparişi alan personel', orderStaff),
                        ('Başlangıç YYYY-MM-DD', orderFrom),
                        ('Bitiş YYYY-MM-DD', orderTo),
                      ]);
                      if (v != null && mounted) {
                        if (v.skip(3).any((d) => d.isNotEmpty && !validBusinessDate(d)) ||
                            v[3].isNotEmpty &&
                                v[4].isNotEmpty &&
                                v[3].compareTo(v[4]) > 0) {
                          _notify('Tarih aralığı geçersiz', error: true);
                          return;
                        }
                        setState(() {
                          orderSearch = v[0];
                          orderStatus = v[1];
                          orderStaff = v[2];
                          orderFrom = v[3];
                          orderTo = v[4];
                          selectedOrder = null;
                        });
                      }
                    },
                    label: const Text('Gelişmiş Filtreler'),
                  ),
                ],
              ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: NohutBrand.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: combined.isEmpty
              ? const NohutEmpty('Sipariş bulunamadı', card: false,
                  text: 'Aramayı veya filtreleri değiştirin.')
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 760;
                    Widget printButton(Json o) => IconButton(
                      visualDensity: VisualDensity.compact,
                      key: ValueKey('orders-print-${o['id']}'),
                      tooltip: 'Ön Fiş Yazdır',
                      icon: const Icon(Icons.print_outlined, size: 19),
                      onPressed: () => _printBillBeforePayment(o),
                    );
                    final rows = <Widget>[
                      if (!compact)
                        Container(
                          color: NohutBrand.fill,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                          child: const Row(children: [
                            SizedBox(width: 70, child: Text('SİPARİŞ', style: Ledger.caps)),
                            SizedBox(width: 150, child: Text('MASA / KAYNAK', style: Ledger.caps)),
                            SizedBox(width: 120, child: Text('SAAT', style: Ledger.caps)),
                            Expanded(child: Text('ÜRÜNLER', style: Ledger.caps)),
                            SizedBox(width: 100, child: Text('TOPLAM',
                              textAlign: TextAlign.right, style: Ledger.caps)),
                            SizedBox(width: 100, child: Text('KALAN',
                              textAlign: TextAlign.right, style: Ledger.caps)),
                            SizedBox(width: 16),
                            SizedBox(width: 112, child: Text('DURUM', style: Ledger.caps)),
                            SizedBox(width: 172, child: Text('İŞLEM', style: Ledger.caps)),
                          ]),
                        ),
                      for (final (i, o) in combined.indexed) ...[
                        if (i > 0 || compact) const Divider(height: 1),
                        InkWell(
                          onTap: () => openOrder(o),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 16, vertical: compact ? 10 : 8),
                            child: compact
                                ? Row(children: [
                                    Icon(iconOf(o), size: 20, color: NohutBrand.green),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text('#${displayOrderNumber(o)} · ${o['table'] == null ? o['source'] : "Masa ${o['table']}"}',
                                            style: const TextStyle(fontWeight: FontWeight.w800)),
                                          Text(itemsOf(o), maxLines: 1,
                                            overflow: TextOverflow.ellipsis),
                                          Text(clock(o), style: muted),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(remaining(o), style: const TextStyle(
                                          fontWeight: FontWeight.w800)),
                                        const SizedBox(height: 3),
                                        StatusPill(statusOf(o)),
                                      ],
                                    ),
                                    if (!isRemote(o)) printButton(o),
                                  ])
                                : Row(children: [
                                    SizedBox(width: 70, child: Text(
                                      '#${displayOrderNumber(o)}',
                                      style: const TextStyle(fontWeight: FontWeight.w800))),
                                    SizedBox(width: 150, child: Row(children: [
                                      Icon(iconOf(o), size: 18, color: NohutBrand.green),
                                      const SizedBox(width: 8),
                                      Flexible(child: Text(
                                        o['table'] == null ? '${o['source']}' : 'Masa ${o['table']}',
                                        maxLines: 1, overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w600))),
                                    ])),
                                    SizedBox(width: 120, child: Text(clock(o), style: muted)),
                                    Expanded(child: Text(itemsOf(o), maxLines: 1,
                                      overflow: TextOverflow.ellipsis)),
                                    SizedBox(width: 100, child: Text(formatTry(total(o)),
                                      textAlign: TextAlign.right)),
                                    SizedBox(width: 100, child: Text(remaining(o),
                                      textAlign: TextAlign.right,
                                      style: TextStyle(fontWeight: FontWeight.w800,
                                        color: !isRemote(o) && orderDueCents(o) > 0
                                            ? NohutBrand.ink : NohutBrand.muted))),
                                    const SizedBox(width: 16),
                                    SizedBox(width: 112, child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: StatusPill(statusOf(o)))),
                                    SizedBox(width: 172, child: Row(children: [
                                      Flexible(
                                        child: TextButton(
                                          style: TextButton.styleFrom(
                                            visualDensity: VisualDensity.compact),
                                          onPressed: () => openOrder(o),
                                          child: Text(
                                            isRemote(o)
                                                ? 'Platform Siparişi' : 'Hesabı Aç',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis),
                                        ),
                                      ),
                                      if (!isRemote(o)) printButton(o),
                                    ])),
                                  ]),
                          ),
                        ),
                      ],
                    ];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: rows,
                    );
                  },
                ),
        ),
      ],
    );
  }

  Json? platformDemo;
  String onlinePlatform = 'Tümü';
  int _onlineView = 0;

  void _showTrendyolOrders() => setState(() {
    page = 'online';
    onlinePlatform = 'Trendyol Go';
    _onlineReturns = false;
    _onlineView++;
  });

  /// Kabul Et / Hazır from a staff phone. The phone never talks to Trendyol;
  /// the laptop validates the worker, finds the package and calls the same
  /// integration as the POS buttons (which re-checks the live status first).
  Future<Map<String, dynamic>> _staffPlatformAction(
      Map<String, dynamic> request) async {
    final data = store.read().data;
    final staffId = request['staffId'];
    final worker = asMaps(data['employees'])
        .where((e) => e['id'] == staffId && e['active'] != false)
        .firstOrNull;
    if (worker == null) throw const FormatException('Çalışan seçin.');
    final action = '${request['action']}';
    if (!const ['accept', 'ready'].contains(action)) {
      throw const FormatException('Desteklenmeyen işlem.');
    }
    final packageId = '${request['packageId'] ?? ''}';
    final order = tgoOrders(data)
        .where((o) => '${o['packageId']}' == packageId && packageId.isNotEmpty)
        .firstOrNull;
    if (order == null) throw const FormatException('Sipariş bulunamadı.');
    final minutes = request['preparationMinutes'];
    final verified = await tgo.updateOrder(
      order,
      action,
      preparationMinutes: minutes is int ? minutes : null,
    );
    return {
      'ok': true,
      'verified': verified,
      'by': worker['name'],
    };
  }

  Widget _online(Json db) => OnlineOrders(
    key: ValueKey(_onlineView),
    orders: tgoOrders(db),
    integration: tgo,
    businessDay: businessDay,
    initialSource: onlinePlatform,
    statementState: db,
    onEditStatement: _edit,
    showReturns: _onlineReturns,
    // Explicit local print for any accepted active ticket, also a second
    // copy (orders are auto-confirmed now). Recheck live state after the
    // operator confirmation; never requeue a ticket that is printing.
    onReprint: (order) async {
      final printed = order['kitchenPrintState'] == 'Kuyruğa gönderildi';
      if (!await confirmAction(
        context,
        printed ? 'Fişi tekrar yazdır?' : 'Sipariş fişini yazdır?',
        printed
            ? 'Bu siparişin fişi daha önce yazdırıldı. Bir kopya daha yazdırılacak.'
            : 'Önce yazıcıyı kontrol edin. Fiş zaten çıktıysa tekrar yazdırmayın.',
        confirm: printed ? 'Tekrar Yazdır' : 'Kontrol Ettim · Yazdır',
      )) return;
      final key = tgoOrderKey(order);
      _edit((data) {
        for (final current in mutableTgoOrders(data)) {
          if (tgoOrderKey(current) == key) {
            queueTgoManualPrint(current, DateTime.now());
          }
        }
      });
    },
  );

  Widget _payments(Json db) {
    final locals = asMaps(db['orders'])
        .where(
          (o) =>
              (o['source'] == 'Masa' || o['source'] == 'Gel-Al') &&
              o['closed'] != true &&
              o['cancelled'] != true &&
              orderDueCents(o) > 0,
        )
        .toList()
      ..sort((a, b) => '${a['createdAt']}'.compareTo('${b['createdAt']}'));
    final totalDue = locals.fold<int>(0, (s, o) => s + orderDueCents(o));
    final paidPart = locals.fold<int>(0, (s, o) => s + orderPaidCents(o));
    final today = dayCollections(db, businessDay);
    final now = DateTime.now();
    Widget stat(IconData icon, String label, String value, String note) =>
        NohutFigure(icon: icon, label: label, value: value, foot: note);
    final stats = [
      stat(Icons.receipt_long_outlined, 'Açık Hesap', '${locals.length}',
        'Ödemesi tamamlanmamış masa ve Gel-Al'),
      stat(Icons.pending_actions_outlined, 'Restoran Alacağı',
        formatTry(totalDue),
        paidPart > 0 ? '${formatTry(paidPart)} kısmen alındı' : 'Tahsil edilecek toplam'),
      stat(Icons.payments_outlined, 'Bugün Nakit', formatTry(today.cashCents),
        'Nakit tahsilat (iade düşülmüş)'),
      stat(Icons.credit_card_outlined, 'Bugün Kart', formatTry(today.cardCents),
        'Kart tahsilat (iade düşülmüş)'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NohutFigures(stats),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: NohutBrand.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (locals.isNotEmpty) const Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: NohutCardHead('Ödeme Bekleyen Hesaplar', subtitle: 'En eskisi üstte'),
              ),
              if (locals.isEmpty)
                const NohutEmpty('Ödeme bekleyen hesap yok', icon: Icons.task_alt, card: false,
                  text: 'Tüm hesaplar ödendi.'),
              for (final o in locals) ...[
                const Divider(height: 1),
                InkWell(
                  onTap: () => _focusOrder(o),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Row(children: [
                      Icon(o['source'] == 'Masa'
                          ? Icons.table_restaurant_outlined
                          : Icons.shopping_bag_outlined,
                        color: NohutBrand.green),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${o['table'] == null ? 'Gel-Al' : 'Masa ${o['table']}'} · #${displayOrderNumber(o)}',
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                            Text(itemsSummary(o, limit: 4), maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                            Row(children: [
                              StaffFace(orderOwnerName(o), size: 20, gap: 6),
                              Expanded(child: Text(
                              '${durationLabel(openMinutes(o, now))} önce · '
                              '${orderOwnerName(o)} · Toplam ${formatTry(orderTotalCents(o))}'
                              '${orderPaidCents(o) > 0 ? ' · Alınan ${formatTry(orderPaidCents(o))}' : ''}',
                              style: const TextStyle(fontSize: 12,
                                color: NohutBrand.muted),
                            ))]),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      StatusPill(localStatusStyle(o)),
                      const SizedBox(width: 10),
                      IconButton(
                        tooltip: 'Ön Fiş Yazdır',
                        icon: const Icon(Icons.print_outlined, size: 19),
                        onPressed: () => _printBillBeforePayment(o),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        onPressed: () => _focusOrder(o),
                        child: Text('Kalan ${formatTry(orderDueCents(o))}'),
                      ),
                    ]),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Row(children: [
          Icon(Icons.info_outline, size: 16, color: NohutBrand.warning),
          SizedBox(width: 6),
          Expanded(
            child: Text(
              'Kart tahsilatı bu sürümde banka POS terminaline otomatik aktarılmaz. Fiziksel mali fiş / ÖKC entegrasyonu yoktur.',
              style: TextStyle(color: NohutBrand.warning, fontSize: 12),
            ),
          ),
        ]),
      ],
    );
  }


  String _staffTab = 'Ekip';
  /// Where a notification of the bell leads.
  void _openNotification(String category) => switch (category) {
    'order.platform' => _switch('online'),
    'reservation' => _switch('reservations'),
    'review' => _switch('reviews'),
    'menu.availability' => _switch('qr-menu'),
    'shift' || 'personal' => _openStaff('Haftalık Çizelge'),
    'payroll' => _openStaff('Maaşlar'),
    'security' => _openStaff('Hesaplar & Yetkiler'),
    'report.daily' => _openFinance('Satış Raporu'),
    'print.error' => _openSettings('Yazıcı'),
    'sync' => _openSettings('Bulut'),
    'backup' => _openSettings('Yedekleme'),
    _ => _switch('tables'),
  };

  String _productsTab = 'En Çok Satan';
  void _openStock() {
    _switch('products');
    setState(() => _productsTab = 'Stok');
  }

  /// Ingredients at or below their warning amount, looked at every few
  /// minutes; each one is told once until it is filled up again.
  List<StockItem> _low = const [];
  final _lowTold = <int>{};
  DateTime? _stockAt;
  bool _lowHidden = false;
  void _warnStock() {
    final now = DateTime.now(), data = store.read().data;
    if (data['stock'] == null || _stockAt != null && now.difference(_stockAt!) < const Duration(minutes: 3)) return;
    _stockAt = now;
    _low = lowStock(data);
    _lowTold.retainWhere((id) => _low.any((i) => i.id == id));
    final fresh = [for (final i in _low) if (_lowTold.add(i.id)) i];
    if (fresh.isEmpty) return;
    _lowHidden = false;
    _windowsToast(title: fresh.length == 1 ? '${fresh.first.name} azaldı' : '${fresh.length} malzeme azaldı',
      body: [for (final i in fresh.take(5)) '${i.name}: ${stockAmount(i.left, i.unit)} kaldı'].join('\n'), open: 'stock', tag: 'stock');
  }

  String _financeTab = 'Özet';
  void _openFinance(String tab) {
    _switch('finance');
    setState(() => _financeTab = tab);
  }

  String _settingsTab = 'Genel';
  void _openSettings(String tab) {
    _switch('settings');
    setState(() => _settingsTab = tab);
  }

  void _openStaff(String tab) {
    _staffTab = tab;
    _switch('staff');
  }

  Widget _staff(Json db) => StaffHub(
    key: ValueKey('staff-hub-$_staffTab'),
    initialTab: _staffTab,
    state: db, edit: _edit, read: () => store.read().data,
    accounts: (employeeId) => AccountsPanel(
        auth: localAuth, employees: asMaps(db['employees']), employeeId: employeeId,
        staffCloudInviteIssuer: _staffCloudInviteIssuer,
        staffCloudInviteInspector: _staffCloudInviteInspector,
        staffCloudInviteRenewal: _staffCloudInviteRenewal,
        yoneticiUrl: lan.staffUrl.replaceFirst('/personel', '/yonetici')),
    connection: _wifi(db),
    saveProfile: _incrementalSync == null ? null : _saveStaffProfile,
    printSlip: _printStaffSlip,
  );

  Future<void> _printStaffSlip(String text) async {
    final settings = store.read().data['settings'] as Map?;
    final printer = '${settings?['printerName'] ?? ''}'.trim();
    if (printer.isEmpty) throw const FormatException('Ayarlar › Yazıcı’dan yazıcı seçin.');
    await windowsPrint(text, printer, settings: settings);
  }

  /// Monday: last week's hours and wages for each person (owner 2026-12-22).
  Future<void> _autoStaffSlips() async {
    if (_staffSlipBusy || !mounted) return;
    _staffSlipBusy = true;
    try {
      final told = await printDueStaffSlips(read: () => store.read().data, edit: _edit,
        print: _printStaffSlip, now: DateTime.now().toUtc());
      if (told != null) _notify(told.$1, error: told.$2);
    } finally {
      _staffSlipBusy = false;
    }
  }

  Future<Map<String, dynamic>> _saveStaffProfile(int employeeId, Map<String, Object?> profile, String? expected) async {
    final credentials = await AgentCredentials.load(WindowsVault(FirstSyncController.agentVaultFile(store.filePath)));
    if (credentials == null) throw const AgentTransportException('not_linked');
    final transport = SupabaseAgentTransport(credentials);
    try {
      return await transport.saveStaffProfile(employeeId, profile, expected: expected);
    } finally {
      transport.close();
    }
  }

  /// Two equal columns side by side, or stacked when the page is narrow
  /// (e.g. Ayarlar with its side navigation on a 1280 px screen).
  Widget _twoColumns(List<Widget> children) => LayoutBuilder(
    builder: (context, c) => c.maxWidth >= 760
        ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: children)
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final w in children)
              if (w is Expanded) w.child
              else if (w is SizedBox) const SizedBox(height: 16)
              else w,
          ]),
  );

  Widget _wifi(Json db) {
    final url = lan.staffUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(
          'Personel Bağlantısı',
          'Android uygulaması için QR + tek seferlik PIN; iPhone için Safari.',
        ),
        _twoColumns(
          [
            Expanded(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            lan.running
                                ? Icons.check_circle
                                : Icons.error_outline,
                            color: lan.running ? NohutBrand.success : NohutBrand.warning,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              lan.running
                                  ? 'Personel bağlantısı hazır'
                                  : 'Personel bağlantısı kapalı',
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Port: ${lan.port}',
                        style: const TextStyle(fontSize: 14),
                      ),
                      if (lan.running) ...[
                        const SizedBox(height: 10),
                        SelectableText(
                          'Telefon adresi (sabit): ${lan.stableUrl}',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          lan.stableNameActive
                              ? 'Wi-Fi IP değişse de bu adres aynı kalır. Olmazsa aşağıdaki IP adresini kullanın.'
                              : 'Sabit ad şu an kapalı; aşağıdaki IP adresini kullanın.',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Text(
                        'SQLite: ${store.filePath}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      const SizedBox(height: 16),
                      if (lan.addresses.isNotEmpty)
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          key: ValueKey(
                            '${lan.selectedIp}:${lan.addresses.join(',')}',
                          ),
                          initialValue:
                              lan.selectedIp != null &&
                                  lan.addresses.contains(lan.selectedIp)
                              ? lan.selectedIp
                              : lan.addresses.first,
                          decoration: const InputDecoration(
                            labelText: 'Laptopun Wi-Fi IPv4 adresi',
                          ),
                          items: lan.addresses
                              .map(
                                (ip) => DropdownMenuItem(
                                  value: ip,
                                  child: Text(ip),
                                ),
                              )
                              .toList(),
                          onChanged: (ip) {
                            if (ip != null) lan.chooseIp(ip);
                          },
                        ),
                      if (lan.error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            lan.error!,
                            style: const TextStyle(color: NohutBrand.danger),
                          ),
                        ),
                      if (!lan.available)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 11),
                          child: Text(
                            'Yerel ağ IPv4 bulunamadı. Telefon QR çalışmayabilir.',
                            style: TextStyle(color: NohutBrand.warning),
                          ),
                        ),
                      const SizedBox(height: 15),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => lan.discover(),
                            icon: const Icon(Icons.refresh),
                            label: const Text('IP Yenile'),
                          ),
                          if (!lan.running)
                            FilledButton(
                              onPressed: lan.starting
                                  ? null
                                  : () => lan.start(),
                              child: const Text('Sunucuyu Başlat'),
                            ),
                          if (lan.running)
                            OutlinedButton(
                              onPressed: () => lan.stop(),
                              child: const Text('Sunucuyu Durdur'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Bağlantı Mantığı',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '1. Laptop ve personel telefonları aynı Wi-Fi\n'
                        '2. Nohut programını açık tutun\n'
                        '3. Personel QR kodunu tarar, adını seçer\n'
                        '4. Siparişler telefon ve kasada birlikte görünür\n'
                        '5. Ödeme ve teslim durumunu aynı hesaptan takip edin',
                        style: TextStyle(height: 1.8, fontSize: 12),
                      ),
                      const SizedBox(height: 11),
                      const Text(
                        'Android uygulamasında ilk kullanımda QR + PIN gerekir. '
                        'Cihaz onaylandıktan sonra otomatik bağlanır. '
                        'iPhone Safari panelinin eski LAN erişimi PIN kullanmaz; '
                        'misafir Wi-Fi ve internet port yönlendirme kullanmayın.',
                        style: TextStyle(
                          fontSize: 11,
                          color: NohutBrand.warning,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(21),
                  child: Column(
                    children: [
                      const Text(
                        'PERSONEL GİRİŞ QR',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 17),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: NohutBrand.line),
                        ),
                        child: lan.running && lan.available
                            ? QrImageView(
                                data: url,
                                size: 215,
                                errorCorrectionLevel: QrErrorCorrectLevel.M,
                              )
                            : const SizedBox(
                                height: 215,
                                width: 215,
                                child: Center(
                                  child: Text(
                                    'Wi-Fi IP bekleniyor',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(height: 13),
                      SelectableText(
                        lan.running ? url : 'Sunucu başlamadı',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 13),
                      FilledButton.icon(
                        onPressed: lan.running
                            ? () {
                                Clipboard.setData(ClipboardData(text: url));
                                _notify('Personel URL kopyalandı');
                              }
                            : null,
                        icon: const Icon(Icons.copy),
                        label: const Text('Bağlantıyı Kopyala'),
                      ),
                      const SizedBox(height: 15),
                      const Divider(height: 28),
                      const Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        children: [
                          Icon(Icons.android, color: NohutBrand.green),
                          Text('ANDROID · NOHUT PERSONEL',
                              style: TextStyle(fontWeight: FontWeight.w800)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      const Text(
                        'Uygulamada QR kodu tarayın, sonra bu PIN’i '
                        'yalnızca bir kez girin.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 9),
                      SelectableText(
                        lan.pairing.pin,
                        style: const TextStyle(
                          fontSize: 30,
                          letterSpacing: 6,
                          fontWeight: FontWeight.w900,
                          color: NohutBrand.green,
                        ),
                      ),
                      Text(
                        '15 dakika geçerlidir · Her eşleştirmeden sonra yenilenir',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11,
                          color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(lan.pairing.rotatePin),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Yeni PIN Oluştur'),
                      ),
                      const Divider(height: 22),
                      const Text('Android Yönetim · İşletme sahibi',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                      TextButton.icon(
                        icon: const Icon(Icons.admin_panel_settings_outlined),
                        label: const Text('Yönetim APK Eşleştir'),
                        onPressed: !lan.available ? null : () async {
                          final approve = await askNotice(context, 'İşletme sahibi yönetici erişimi',
                            'Yalnızca işletme sahibinin cihazına verin. Eski finans anahtarı iptal edilir.',
                            confirm: 'Oluştur', tone: NoticeTone.warning);
                          if (!approve || !context.mounted) return;
                          try {
                            final secret = await lan.financeSync.rotateOwnerKey();
                            if (!context.mounted) return;
                            final pairingCode = jsonEncode({
                              'host': 'http://' + lan.selectedIp! + ':' + lan.port.toString(),
                              'serverId': lan.pairing.serverId, 'key': secret,
                            });
                            await showDialog<void>(context: context,builder:(ctx)=>AlertDialog(
                              title:const Text('Nohut Yönetim · Güvenli eşleştirme'),
                              content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
                                QrImageView(data:pairingCode,size:220),
                                const Text('Yalnızca yetkili yönetici cihazında okutun.'),
                                SelectableText(pairingCode),
                              ])),
                              actions:[
                                TextButton(onPressed:()async {await Clipboard.setData(ClipboardData(text:pairingCode));},child:const Text('Kopyala')),
                                TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Kapat')),
                              ]));
                          } catch(e) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                              noticeBar('Yönetim eşleştirme: ' + e.toString()));
                          }
                        }),
                      const Divider(height: 22),
                      const Text('Android Finans Erişimi',
                        style: TextStyle(fontWeight: FontWeight.w800)),
                      const Text('Yalnızca güvenilen yönetici cihazına verin. '
                        'Yeni anahtar eski finans anahtarını iptal eder.'),
                      TextButton.icon(
                        icon: const Icon(Icons.vpn_key_outlined),
                        label: const Text('Finans Anahtarı Oluştur'),
                        onPressed: () async {
                          final confirmed = await askNotice(context, 'Finans erişimi oluşturulsun mu?',
                            'Bu anahtar giderleri değiştirme, maaşları ve finans raporlarını okuma yetkisi verir. '
                            'Eski anahtarlar geçersiz olur. Yalnızca yöneticiye verin.',
                            confirm: 'Oluştur', tone: NoticeTone.warning);
                          if (!confirmed || !context.mounted) return;
                          try {
                            final key = await lan.financeSync.rotateKey();
                            if (!context.mounted) return;
                            await showDialog<void>(context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Android Finans Anahtarı'),
                                content: SelectableText(key),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx),
                                    child: const Text('Kapat')),
                                ],
                              ));
                          } catch (_) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                noticeBar('Finans anahtarı kaydedilemedi.', tone: NoticeTone.danger));
                            }
                          }
                        },
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.lock_outline),
                        label: const Text('Finans Erişimini Kapat'),
                        onPressed: () async {
                          try {
                            await lan.financeSync.revoke();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                noticeBar('Finans erişimi kapatıldı.'));
                            }
                          } catch (_) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                noticeBar('Finans erişimi kapatılamadı.', tone: NoticeTone.danger));
                            }
                          }
                        },
                      ),
                      if (lan.pairing.devices.isNotEmpty) ...[
                        const Divider(height: 22),
                        const Text('Eşleştirilmiş Android cihazlar',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                        for (final device in lan.pairing.devices)
                          if (device['revoked'] != true)
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.smartphone),
                              title: Text('${device['name']}'),
                              trailing: TextButton(
                                onPressed: () => setState(() =>
                                  lan.pairing.revoke('${device['id']}')),
                                child: const Text('Erişimi Kaldır'),
                              ),
                            ),
                      ],
                      const Text(
                        'iPhone · Safari Web Paneli',
                        style: TextStyle(
                          color: NohutBrand.muted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _notice(
          'Gerçek fiziksel Windows laptopta test edilmelidir. Bu uygulama dış internete açılmamalıdır. QR menü sipariş vermek için değil, personel uygulamasını açmak içindir.',
        ),
      ],
    );
  }

  Widget _firstSyncPanel() => FirstSyncPanel(controller: firstSync,
    provision: defaultTargetPlatform == TargetPlatform.windows
        ? productionProvisioning(FirstSyncController.agentVaultFile(store.filePath)) : null);

  SettingsStatus get _cloudStatus {
    final runtime = _incrementalSync;
    if (runtime == null) {
      return _incrementalStartupFailed ? (ok: false, text: 'Senkronizasyon başlatılamadı')
          : (ok: null, text: 'Bu bilgisayarda kapalı');
    }
    try {
      if (!runtime.active) return (ok: null, text: 'İlk senkronizasyon bekleniyor');
      final s = runtime.status;
      if (s.stopped) return (ok: false, text: 'Eşitleme durdu');
      if (s.lastError != null) return (ok: false, text: 'Bağlantı sorunu · ${s.pending} kayıt bekliyor');
      return (ok: true, text: s.pending > 0 ? '${s.pending} kayıt gönderiliyor' : 'Güncel');
    } catch (_) {
      return (ok: false, text: 'Durum okunamadı');
    }
  }

  Widget _settings(Json db) => SimpleSettings(
    key: ValueKey('settings-$_settingsTab'),
    initialTab: _settingsTab,
    state: db,
    edit: _edit,
    store: store,
    qrSync: qrSync,
    tgoIntegration: tgo,
    secondaryIntegrationPanel: sharedIntegrationImportEnabled && !nohutTestBuild && defaultTargetPlatform == TargetPlatform.windows ? SecondaryIntegrationPanel(agentFile: FirstSyncController.agentVaultFile(store.filePath)) : null,
    importSavedTrendyolConfig: sharedIntegrationImportEnabled && !nohutTestBuild && defaultTargetPlatform == TargetPlatform.windows ? () => confirmSavedIntegrationImport(context, agentFile: FirstSyncController.agentVaultFile(store.filePath), databaseFile: store.filePath, trendyolVault: tgo.vault, google: false) : null,
    importSavedGoogleConfig: sharedIntegrationImportEnabled && !nohutTestBuild && defaultTargetPlatform == TargetPlatform.windows ? () => confirmSavedIntegrationImport(context, agentFile: FirstSyncController.agentVaultFile(store.filePath), databaseFile: store.filePath, trendyolVault: tgo.vault, google: true) : null,
    onTestOnlineSound: (platform) => unawaited(
      onlineSound.play(platform, 0).catchError((Object _) {}),
    ),
    onTestStaffSound: queueStaffPhoneOrderSoundTwice,
    toasts: _toasts,
    autostart: Platform.isWindows && !nohutTestBuild ? _autostart : null,
    updater: _runsServices && !nohutTestBuild ? _updater : null,
    onCheckAll: _runsServices ? _checkAll : null,
    onOpenGoogle: () => _switch('google'),
    onOpen: _switch,
    onOpenRates: () => _openFinance('Satış Raporu'),
    googleStatus: google.connected ? (ok: true, text: 'Bağlı') : (ok: null, text: 'Bağlı değil'),
    cloudStatus: _cloudStatus,
    backupPanel: BackupPanel(service: backups, restore: restorer),
    cloudPanel: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_incrementalSync != null) IncrementalSyncStatusCard(runtime: _incrementalSync!),
      if (_incrementalStartupFailed) const Text('Sürekli senkronizasyon başlatılamadı. Yerel kayıtlar korunuyor.'),
      // Done once per computer; afterwards only a check stays available.
      if (firstSync.active) ExpansionTile(key: const ValueKey('first-sync-done'),
        title: const Text('İlk senkronizasyon · tamamlandı'), children: [_firstSyncPanel()])
      else _firstSyncPanel(),
    ]),
    pinPanel: widget.requirePin ? PinChangeCard(lock: windowsPin) : null,
  );

  Widget _notice(String text) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: NohutBrand.warningSoft,
      border: Border.all(color: NohutBrand.warningLine),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      text,
      style: const TextStyle(
        color: NohutBrand.warning,
        fontSize: 12,
        height: 1.5,
      ),
    ),
  );
}
