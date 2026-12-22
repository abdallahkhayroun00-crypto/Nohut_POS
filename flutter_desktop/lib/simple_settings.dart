/// Ayarlar (redesigned 2026-12-22 on the owner's word: read the logic, drop
/// what is useless, fix, add). Seven pages, each with only things that can be
/// changed or that tell the owner something is wrong. Staff, accounts and
/// phones live in the Personel section; menu settings in QR Menü Yönetimi.
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'cloud_capabilities.dart';
import 'daily_report_ui.dart';
import 'first_sync_ui.dart' show FirstSyncController;
import 'ledger_ui.dart';
import 'online_orders.dart';
import 'operations_ui.dart';
import 'partner_connection_check.dart';
import 'partner_credentials.dart';
import 'payroll_reminders.dart';
import 'platform_net.dart' show deliveryDeductionPercent;
import 'pos_logic.dart';
import 'pos_store.dart';
import 'pos_update.dart';
import 'qr_menu_sync.dart';
import 'qr_publisher_settings.dart';
import 'receipt_settings.dart';
import 'service_watch.dart';
import 'supabase_agent_transport.dart';
import 'trendyol_go_readonly.dart';
import 'trendyol_go_ui.dart';
import 'trendyol_saved_config.dart';
import 'ui_zoom.dart';
import 'windows_autostart.dart';
import 'windows_toast_settings.dart';
import 'windows_toasts.dart';
import 'windows_vault.dart';
import 'notice.dart';

/// One line of the Durum page. [ok] null = not set up, nothing is wrong.
typedef SettingsStatus = ({bool? ok, String text});

/// Backup health from the saved settings: older than two days needs a look.
SettingsStatus backupStatus(Map settings, DateTime now) {
  final error = '${settings['backupLastError'] ?? ''}';
  final last = DateTime.tryParse('${settings['backupLastSuccessAt'] ?? ''}');
  if (last == null) return (ok: false, text: 'Henüz yedek alınmadı');
  final days = now.toUtc().difference(last.toUtc()).inDays;
  final when = days == 0 ? 'Son yedek bugün' : 'Son yedek $days gün önce';
  if (error.isNotEmpty) return (ok: false, text: '$when · son deneme başarısız');
  if (settings['backupAuto'] != true) return (ok: false, text: '$when · otomatik yedek kapalı');
  return (ok: days <= 2, text: '$when · otomatik');
}

class SimpleSettings extends StatefulWidget {
  const SimpleSettings({
    super.key,
    this.initialTab = 'Genel',
    required this.state,
    required this.edit,
    required this.store,
    required this.qrSync,
    required this.tgoIntegration,
    required this.onOpenGoogle,
    this.onOpen,
    this.onOpenRates,
    this.googleStatus,
    this.cloudStatus,
    this.onTestOnlineSound,
    this.onTestStaffSound,
    this.toasts,
    this.autostart,
    this.updater,
    this.onCheckAll,
    this.importSavedTrendyolConfig,
    this.importSavedGoogleConfig,
    this.secondaryIntegrationPanel,
    this.backupPanel,
    this.cloudPanel,
    this.pinPanel,
  });
  final String initialTab;
  final Json state;
  final EditState edit;
  final PosStore store;
  final QrMenuAutoSync qrSync;
  final TrendyolGoReadonly tgoIntegration;
  final VoidCallback onOpenGoogle;

  /// Opens another section of the POS (its sidebar id).
  final ValueChanged<String>? onOpen;

  /// Finans & Raporlar › Satış Raporu, where the platform cuts are kept.
  final VoidCallback? onOpenRates;
  final SettingsStatus? googleStatus, cloudStatus;
  final ValueChanged<String>? onTestOnlineSound;
  final VoidCallback? onTestStaffSound;
  final WindowsToasts? toasts;
  final WindowsAutostart? autostart;
  final PosUpdater? updater;
  /// Ayarlar › Durum: "Her Şeyi Dene".
  final VoidCallback? onCheckAll;
  final Future<int> Function()? importSavedTrendyolConfig;
  final Future<int> Function()? importSavedGoogleConfig;
  final Widget? secondaryIntegrationPanel;
  final Widget? backupPanel, cloudPanel, pinPanel;
  @override
  State<SimpleSettings> createState() => _SimpleSettingsState();
}

class _SimpleSettingsState extends State<SimpleSettings> {
  late String tab = widget.initialTab;
  String navSearch = '';
  bool _sharingGoogle = false;

  Map get settings => widget.state['settings'] as Map? ?? const {};
  bool _on(String key) => settings[key] != false;
  void _set(String key, Object? value) => widget.edit((s) =>
      (s.putIfAbsent('settings', () => <String, dynamic>{}) as Map)[key] = value);

  Future<void> _shareGoogle() async {
    final action = widget.importSavedGoogleConfig;
    if (action == null || _sharingGoogle) return;
    final approved = await askNotice(context, 'Google · Buluta Güvenli Kaydet',
      'Mevcut Google bağlantısı güvenli bulut kasasına aktarılacak. Yerel bağlantı korunur; '
      'yeniden Google girişi gerekmez, bağlantı geçerli olmalıdır.', confirm: 'Sahip olarak doğrula');
    if (!approved || !mounted) return;
    setState(() => _sharingGoogle = true);
    void say(String text) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(noticeBar(text));
    }
    try {
      await action();
      say('Google bağlantısı bulutta güvenli olarak kaydedildi.');
    } catch (e) {
      say(savedConfigMessage(e));
    } finally {
      if (mounted) setState(() => _sharingGoogle = false);
    }
  }

  late final CloudCapabilitiesSource? _cloud = Platform.isWindows
      ? CloudCapabilitiesSource(credentials: () => AgentCredentials.load(
          WindowsVault(FirstSyncController.agentVaultFile(widget.store.filePath))))
      : null;

  Widget _managed(String title, bool Function(CloudCapabilities) on, Widget child) =>
      CloudManaged(source: _cloud, title: title, isManaged: on, child: child);

  // ---- building blocks

  Widget _sheet(String title, List<Widget> children, {String? subtitle, Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: LedgerSheet(child: Material(type: MaterialType.transparency, child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LedgerHead(title: title, size: 19, subtitle: subtitle, trailing: trailing),
        ...children,
      ]))));

  Widget _switch(String key, String label, String note, bool value, ValueChanged<bool> change,
      {bool rule = true}) => LedgerLine(label: label, note: note, rule: rule,
    trailing: Switch.adaptive(key: ValueKey(key), value: value, onChanged: change));

  Color _tone(bool? ok) => ok == null ? Ledger.muted : ok ? Ledger.credit : Ledger.debit;

  // ---- Durum

  SettingsStatus get _printer {
    final name = '${settings['printerName'] ?? ''}'.trim();
    final unclear = unclearPrintJobs(widget.state).length;
    if (unclear > 0) return (ok: false, text: '$unclear fişin çıkıp çıkmadığı belli değil');
    return name.isEmpty ? (ok: null, text: 'Yazıcı seçilmedi · XP-237B denenir') : (ok: true, text: name);
  }

  SettingsStatus get _trendyol {
    final t = widget.tgoIntegration;
    final on = t.status.startsWith('Bağlı ·');
    if (t.error.isNotEmpty) return (ok: false, text: t.error);
    return (ok: on ? true : null, text: t.lastSync.isEmpty ? t.status : '${t.status} · ${t.lastSync}');
  }

  SettingsStatus get _qr {
    if (!widget.qrSync.enabled) return (ok: null, text: 'Otomatik eşitleme kapalı');
    final e = widget.qrSync.lastError;
    return e != null ? (ok: false, text: e) : (ok: true, text: 'Kendiliğinden güncellenir');
  }

  Widget _statusPage() {
    final lines = <(String, String, IconData, SettingsStatus, VoidCallback)>[
      ('printer', 'Fiş yazıcısı', Icons.print_outlined, _printer, () => _go('Yazıcı')),
      ('trendyol', 'Trendyol Go', Icons.delivery_dining_outlined, _trendyol, () => _go('Entegrasyonlar')),
      if (widget.cloudStatus case final s?)
        ('cloud', 'Bulut ve telefonlar', Icons.cloud_sync_outlined, s, () => _go('Bulut')),
      ('backup', 'Yedek', Icons.backup_outlined, backupStatus(settings, DateTime.now()), () => _go('Yedekleme')),
      ('qr', 'QR menü', Icons.qr_code_2_outlined, _qr, () => widget.onOpen?.call('qr-menu')),
      if (widget.googleStatus case final s?)
        ('google', 'Google İşletme Profili', Icons.storefront_outlined, s, widget.onOpenGoogle),
    ];
    final wrong = lines.where((l) => l.$4.ok == false).length;
    return _sheet(wrong == 0 ? 'Her şey yolunda' : '$wrong konu ilgi istiyor', [
      for (final (i, (id, label, icon, s, open)) in lines.indexed)
        InkWell(key: ValueKey('settings-status-$id'), onTap: open,
          child: LedgerLine(label: label, rule: i < lines.length - 1,
            leading: Icon(icon, size: 20, color: NohutBrand.green),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380),
                child: LedgerStatus(s.text, _tone(s.ok))),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, size: 18, color: Ledger.muted),
            ]))),
    ], subtitle: 'Bu bilgisayar ve bağlantıları. Satıra dokununca ayarı açılır.',
      trailing: widget.onCheckAll == null ? null : FilledButton.icon(key: const ValueKey('check-all'),
        onPressed: widget.onCheckAll, icon: const Icon(Icons.fact_check_outlined, size: 18),
        label: const Text('Her Şeyi Dene')));
  }

  // ---- Bildirimler & Sesler

  static const _days = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];

  Future<void> _addTime(List<String> now, void Function(List<String>) save) async {
    final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 18, minute: 0),
      helpText: 'Hatırlatma saati');
    if (t == null) return;
    save([...now, '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}']);
  }

  Widget _times(String key, String label, String note, List<String> times, void Function(List<String>) save) =>
    LedgerLine(label: label, note: note, trailing: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final t in times)
        InputChip(key: ValueKey('$key-$t'), label: Text(t), visualDensity: VisualDensity.compact,
          deleteButtonTooltipMessage: 'Kaldır',
          onDeleted: times.length == 1 ? null : () => save([...times]..remove(t))),
      if (times.length < 4) IconButton(key: ValueKey('$key-add'), tooltip: 'Saat ekle',
        icon: const Icon(Icons.add, size: 20), onPressed: () => _addTime(times, save)),
    ]));

  List<Widget> _notifications() {
    final pay = PayrollReminderSettings.of(widget.state);
    void save({bool? enabled, int? offset, List<String>? sunday, List<String>? payday}) => widget.edit((s) =>
        savePayrollReminderSettings(s, enabled: enabled, paydayOffset: offset, sundayTimes: sunday, paydayTimes: payday));
    return [
      if (widget.toasts case final toasts?) _sheet('Windows bildirimleri', [
        WindowsToastSettings(toasts: toasts, on: _on(windowsToastsSettingKey),
          change: (v) => _set(windowsToastsSettingKey, v)),
      ], subtitle: 'Program küçükken veya başka pencere açıkken de ekranın köşesinde görünür.'),
      _sheet('Sesler', [
        _switch('sound-staff', 'Masa / Gel-Al siparişi', 'Personel telefondan sipariş girince çalar.',
          _on('soundAlerts'), (v) => _set('soundAlerts', v)),
        _switch('sound-online', 'Online sipariş', 'Her yeni siparişte bir kez, 3 saniye. Uyarı, sipariş kabul edilene kadar ekranda kalır.',
          _on('onlineOrderSound'), (v) => _set('onlineOrderSound', v)),
        _switch('sound-review', 'Yeni yorum', 'Trendyol Go veya Google yorumu gelince çalar.',
          _on('reviewNotificationSound'), (v) => _set('reviewNotificationSound', v)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('Dinle:', style: Ledger.small),
          if (widget.onTestStaffSound != null)
            OutlinedButton.icon(key: const ValueKey('sound-test-staff'), onPressed: widget.onTestStaffSound,
              icon: const Icon(Icons.volume_up_outlined, size: 18), label: const Text('Masa')),
          // One melody for all platforms (owner 2026-12-22).
          OutlinedButton.icon(key: const ValueKey('test-online-sound'),
            onPressed: widget.onTestOnlineSound == null ? null : () => widget.onTestOnlineSound!('Trendyol Go'),
            icon: const Icon(Icons.volume_up_outlined, size: 18), label: const Text('Online sipariş')),
        ]),
      ], subtitle: 'Ses düzeyi Windows’un ses ayarından değişir.'),
      _sheet('Bekleme süreleri', [
        ServiceWatchSettings(state: widget.state, save: _set),
      ], subtitle: 'Geciken siparişler ve uzun süre açık kalan masalar.'),
      _sheet('Gün Sonu Raporu', [DailyReportSettings(state: widget.state, edit: widget.edit)],
        subtitle: 'Kapanış saatinde Yönetici telefonuna günün özeti gider.'),
      _sheet('Mesai ve maaş hatırlatmaları', [
        _switch('payroll-reminders', 'Hatırlatmalar', 'Kapalıyken yalnız gönderilen mesai ve yazılan ödeme bildirilir.',
          pay.enabled, (v) => save(enabled: v), rule: true),
        LedgerLine(label: 'Maaş ödeme günü',
          note: 'Çalışılan haftadan sonraki gün. Geçince ödeme “gecikmiş” görünür.',
          trailing: DropdownButton<int>(key: const ValueKey('payday-offset'), value: pay.paydayOffset,
            underline: const SizedBox.shrink(),
            items: [for (var d = 7; d <= 13; d++) DropdownMenuItem(value: d, child: Text(_days[d - 7]))],
            onChanged: (v) { if (v != null) save(offset: v); })),
        if (pay.enabled) ...[
          _times('remind-sunday', 'Pazar · Personele', 'Haftalık mesaisini göndermeyene hatırlatılır.',
            pay.sundayTimes, (v) => save(sunday: v)),
          _times('remind-payday', 'Ödeme günü · Yöneticiye', 'Ödenmemiş maaş varsa hatırlatılır.',
            pay.paydayTimes, (v) => save(payday: v)),
        ],
      ]),
    ];
  }

  // ---- Entegrasyonlar

  Widget _connection(String id, String title, SettingsStatus s, List<Widget> children, {String? rate}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: LedgerSheet(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), child: Material(
      type: MaterialType.transparency, child: ExpansionTile(
        key: ValueKey('connection-$id'),
        shape: const Border(), collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 14),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        title: Text(title, style: Ledger.title(18)),
        subtitle: Padding(padding: const EdgeInsets.only(top: 5), child: LedgerStatus(s.text, _tone(s.ok))),
        children: [
          if (rate != null) LedgerLine(label: 'Platform kesintisi',
            note: 'Net tutar bununla hesaplanır. Finans & Raporlar › Satış Raporu’nda değişir.',
            amount: rate,
            trailing: TextButton(key: ValueKey('rate-$id'), onPressed: widget.onOpenRates, child: const Text('Değiştir'))),
          const SizedBox(height: 10),
          ...children,
        ]))));

  String _rate(String source) {
    final p = deliveryDeductionPercent(widget.state, source);
    return p == null ? 'Girilmedi' : '%${p == p.roundToDouble() ? p.round() : '$p'.replaceAll('.', ',')}';
  }

  List<Widget> _connections() {
    final audit = asMaps(widget.state['tgoOperationAudit']).reversed.take(20).toList();
    const noLive = (ok: null, text: 'Canlı sipariş yok · raporu dosyayla eklenir');
    return [
      _connection('trendyol', 'Trendyol Go', _trendyol, [
        _managed('Trendyol Go', (c) => c.has(CloudProvider.trendyolGo),
          TgoSettingsPanel(integration: widget.tgoIntegration, importSavedConfig: widget.importSavedTrendyolConfig)),
        if (audit.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text('SON İŞLEMLER', style: Ledger.caps),
          for (final r in audit)
            LedgerLine(label: '${r['action']} · #${r['orderNumber']}', note: '${r['at']} · ${r['result']}'),
        ],
      ], rate: _rate('Trendyol Go')),
      _connection('yemeksepeti', 'Yemeksepeti', noLive, [
        _managed('Yemeksepeti', (c) => c.has(CloudProvider.yemeksepeti), PartnerCredentialsCard(
          partner: PartnerApi.yemeksepeti, databasePath: widget.store.filePath,
          portalUrl: onlinePartners['Yemeksepeti']!.url,
          documentationUrl: 'https://developers.deliveryhero.com/documentation/pos.html')),
      ], rate: _rate('Yemeksepeti')),
      _connection('migros', 'Migros Yemek', noLive, [
        _managed('Migros Yemek', (c) => c.has(CloudProvider.migrosYemek), PartnerCredentialsCard(
          partner: PartnerApi.migrosYemek, databasePath: widget.store.filePath,
          portalUrl: onlinePartners['Migros Yemek']!.url)),
      ], rate: _rate('Migros Yemek')),
      _connection('google', 'Google İşletme Profili',
        widget.googleStatus ?? (ok: null, text: 'Yorumlar, puan ve çalışma saatleri'), [
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(key: const ValueKey('settings-open-google'), onPressed: widget.onOpenGoogle,
            icon: const Icon(Icons.storefront_outlined, size: 18), label: const Text('Google İşletme Profili’ni Aç')),
          if (widget.importSavedGoogleConfig != null)
            OutlinedButton.icon(onPressed: _sharingGoogle ? null : _shareGoogle,
              icon: const Icon(Icons.cloud_upload_outlined, size: 18),
              label: Text(_sharingGoogle ? 'Kaydediliyor…' : 'Buluta Güvenli Kaydet')),
        ]),
      ]),
      _connection('qr', 'QR menü yayını', _qr, [
        _managed('QR Menü yayıncısı (GitHub)', (c) => c.qrPublish, QrPublisherSettingsPanel(
          state: widget.state, edit: widget.edit, databasePath: widget.store.filePath)),
      ]),
      if (widget.secondaryIntegrationPanel != null)
        _connection('secondary', 'İkinci bilgisayar', (ok: null, text: 'Aynı bağlantıları başka bir bilgisayarda kullanmak için'),
          [widget.secondaryIntegrationPanel!]),
    ];
  }

  // ---- page

  void _go(String id) => setState(() => tab = id);

  List<_SettingsPage> get _pages => [
    const _SettingsPage('Genel', 'Durum', '', Icons.fact_check_outlined,
      'özet durum bağlantı sorun genel windows açılınca otomatik başlat aç ekran boyutu zoom küçült büyüt yakınlaştır güncelleme sürüm yenilikler dene test kontrol'),
    const _SettingsPage('Yazıcı', 'Yazıcı & Fiş', 'RESTORAN', Icons.print_outlined,
      'xp-237b kağıt fiş logo hizalama esc/pos test böl parça'),
    const _SettingsPage('Bildirimler', 'Bildirimler & Sesler', 'RESTORAN', Icons.notifications_active_outlined,
      'ses alarm uyarı bildirim geciken bekleme süre masa renk turuncu kırmızı yorum gün sonu kapanış saat tatil maaş ödeme günü mesai hatırlatma'),
    const _SettingsPage('Entegrasyonlar', 'Entegrasyonlar', 'RESTORAN', Icons.hub_outlined,
      'trendyol yemeksepeti migros google api qr yayın kesinti komisyon oran'),
    if (widget.pinPanel != null)
      const _SettingsPage('Güvenlik', 'Güvenlik', 'BİLGİSAYAR', Icons.lock_outline,
        'pin şifre güvenlik erişim'),
    if (widget.cloudPanel != null)
      const _SettingsPage('Bulut', 'Bulut & Senkronizasyon', 'BİLGİSAYAR', Icons.cloud_sync_outlined,
        'bulut senkronizasyon supabase ilk eşitleme telefon'),
    const _SettingsPage('Yedekleme', 'Yedekleme & Geri Yükleme', 'BİLGİSAYAR', Icons.backup_outlined,
      'yedek geri yükle veritabanı şifreli anahtar'),
  ];

  @override
  Widget build(BuildContext context) {
    final pages = _pages;
    final page = pages.firstWhere((p) => p.id == tab, orElse: () => pages.first);
    final content = switch (page.id) {
      'Yazıcı' => <Widget>[ReceiptSettings(state: widget.state, edit: widget.edit)],
      'Bildirimler' => _notifications(),
      'Entegrasyonlar' => _connections(),
      'Güvenlik' => <Widget>[
        widget.pinPanel!,
        _sheet('Personel hesapları', [
          LedgerLine(label: 'Kullanıcı adları, telefon PIN’leri ve yetkiler', rule: false,
            note: 'Personel bölümünde, herkesin kendi sayfasında.',
            trailing: TextButton(key: const ValueKey('settings-open-staff'),
              onPressed: () => widget.onOpen?.call('staff'), child: const Text('Personel’i Aç'))),
        ]),
      ],
      'Bulut' => <Widget>[widget.cloudPanel!],
      'Yedekleme' => <Widget>[
        _sheet('Yedekleme ve Geri Yükleme', [
          const SizedBox(height: 14),
          widget.backupPanel ?? const Text('Yedekleme bu ekranda kullanılamıyor.'),
          ExpansionTile(tilePadding: EdgeInsets.zero, title: const Text('Veritabanı konumu'),
            children: [SelectableText(widget.store.filePath)]),
        ], subtitle: 'Yedekler şifrelidir; kurtarma anahtarı sizdedir. Hiçbir yedek kendiliğinden silinmez.'),
      ],
      _ => <Widget>[
        _statusPage(),
        _sheet('Bu bilgisayar', [
          UiZoomSetting(save: (v) => _set(uiZoomKey, v)),
          if (widget.autostart case final autostart?) ...[
            const Divider(height: 1, color: Ledger.rule),
            WindowsAutostartSetting(autostart: autostart),
          ],
          if (widget.updater case final updater?) ...[
            const Divider(height: 1, color: Ledger.rule),
            PosUpdateSetting(updater: updater, auto: (widget.state['settings'] as Map?)?[autoUpdateKey] != false,
              onAuto: (v) => _set(autoUpdateKey, v),
              autoDownload: (widget.state['settings'] as Map?)?[autoDownloadKey] != false,
              onAutoDownload: (v) => _set(autoDownloadKey, v)),
          ],
        ]),
      ],
    };
    return LayoutBuilder(builder: (context, box) {
      final body = Column(key: ValueKey('settings-page-${page.id}'),
        crossAxisAlignment: CrossAxisAlignment.stretch, children: content);
      if (box.maxWidth < 900) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _searchField(), const SizedBox(height: 10), _compactNav(page.id), const SizedBox(height: 16), body]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 236, child: _sideNav(page.id)),
        const SizedBox(width: 26),
        Expanded(child: body),
      ]);
    });
  }

  Widget _searchField() => TextField(
    key: const ValueKey('settings-search'),
    decoration: const InputDecoration(isDense: true, hintText: 'Ayarlarda ara', prefixIcon: Icon(Icons.search, size: 20)),
    onChanged: (v) => setState(() => navSearch = v),
    // Enter opens the first match.
    onSubmitted: (_) { if (navSearch.trim().isNotEmpty && _filtered.isNotEmpty) _go(_filtered.first.id); },
  );

  /// Turkish letters are matched with and without their marks.
  static String _plain(String s) => s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase()
      .replaceAll('ı', 'i').replaceAll('ş', 's').replaceAll('ğ', 'g').replaceAll('ü', 'u')
      .replaceAll('ö', 'o').replaceAll('ç', 'c');

  List<_SettingsPage> get _filtered {
    final q = _plain(navSearch.trim());
    return q.isEmpty ? _pages : _pages.where((p) => _plain('${p.label} ${p.keywords}').contains(q)).toList();
  }

  Widget _sideNav(String open) {
    final pages = _filtered;
    final groups = {for (final p in pages) p.group};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _searchField(),
      const SizedBox(height: 10),
      if (pages.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Eşleşen ayar yok.', style: Ledger.small)),
      for (final g in groups) ...[
        if (g.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(14, 18, 8, 6),
          child: Text(g, style: Ledger.caps)),
        for (final p in pages.where((p) => p.group == g))
          InkWell(key: ValueKey('settings-nav-${p.id}'), onTap: () => _go(p.id), child: Container(
            padding: const EdgeInsets.fromLTRB(11, 11, 8, 11),
            decoration: BoxDecoration(color: open == p.id ? Colors.white : null,
              border: Border(left: BorderSide(width: 3,
                color: open == p.id ? NohutBrand.green : Colors.transparent))),
            child: Row(children: [
              Icon(p.icon, size: 19, color: open == p.id ? NohutBrand.green : Ledger.muted),
              const SizedBox(width: 11),
              Expanded(child: Text(p.label, style: TextStyle(fontSize: 14, color: Ledger.ink,
                fontWeight: open == p.id ? FontWeight.w800 : FontWeight.w500))),
            ]))),
      ],
    ]);
  }

  Widget _compactNav(String open) => Wrap(spacing: 8, runSpacing: 8, children: [
    for (final p in _filtered)
      ChoiceChip(key: ValueKey('settings-nav-${p.id}'), label: Text(p.label), selected: open == p.id,
        onSelected: (_) => _go(p.id)),
  ]);
}

class _SettingsPage {
  const _SettingsPage(this.id, this.label, this.group, this.icon, this.keywords);
  final String id, label, group, keywords;
  final IconData icon;
}
