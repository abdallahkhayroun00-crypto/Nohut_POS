import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as paths;

import 'brand.dart';
import 'ledger_ui.dart';
import 'notice.dart';
import 'nohut_ui.dart';
import 'partner_connection_check.dart';
import 'test_build.dart';
import 'windows_vault.dart';
import 'trendyol_go_ui.dart' show openExternalPage;

/// Stores partner credentials under Windows DPAPI and displays manual checks.
class PartnerCredentialsCard extends StatefulWidget {
  const PartnerCredentialsCard({
    super.key,
    required this.partner,
    required this.databasePath,
    required this.portalUrl,
    this.documentationUrl,
    this.credentialVault,
  });

  final PartnerApi partner;
  final String databasePath, portalUrl;
  final String? documentationUrl;
  final WindowsVault? credentialVault;

  @override
  State<PartnerCredentialsCard> createState() => _PartnerCredentialsCardState();
}

class _PartnerCredentialsCardState extends State<PartnerCredentialsCard> {
  late final WindowsVault vault =
      widget.credentialVault ??
      WindowsVault(
        File(
          paths.join(
            Platform.environment['APPDATA'] ??
                paths.dirname(widget.databasePath),
            'NohutFalafel',
            widget.partner == PartnerApi.yemeksepeti
                ? 'yemeksepeti-credentials.dpapi'
                : 'migros-yemek-credentials.dpapi',
          ),
        ),
      );
  bool busy = true;
  bool checking = false;
  bool saved = false;
  String restaurantId = '';
  String chainId = '';
  String apiBase = '';
  /// Saved by the old form: shown as not verified, never tested or reused.
  bool stale = false;
  String message = '';
  PartnerCheckResult? checkResult;

  bool get isMigros => widget.partner == PartnerApi.migrosYemek;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final details = await vault.load();
      if (!mounted) return;
      setState(() {
        stale = details != null && details['apiKey'] != null && !partnerRecordCurrent(details);
        saved = details != null && details['apiKey'] != null && !stale;
        restaurantId = saved ? '${details!['restaurantId'] ?? ''}' : '';
        chainId = saved ? '${details!['chainId'] ?? ''}' : '';
        apiBase = saved ? '${details!['apiBase'] ?? ''}' : '';
        message = '';
        busy = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          message = 'Windows güvenli kasası okunamadı.';
        });
      }
    }
  }

  Future<void> _configure() async {
    if (busy) return;
    final form = GlobalKey<FormState>();
    var nextRestaurant = restaurantId;
    var nextChain = chainId;
    var nextAddress = apiBase;
    var key = '';
    var secret = '';
    var webhookSecret = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${widget.partner.label} · API Bilgileri'),
        content: SizedBox(
          width: 435,
          child: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isMigros
                        ? 'Migros paneli → Restoran Bilgileri → POS Entegrasyonları '
                          'ekranındaki üç bilgiyi girin.'
                        : 'Delivery Hero’nun restoran POS entegrasyonu için verdiği bilgileri '
                          'girin. Mağaza/market Partner API bilgileri (client_id, '
                          'client_secret) burada çalışmaz.',
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  _field(
                    key: 'partner-chain',
                    label: isMigros ? 'Zincir ID' : 'Chain Code',
                    icon: Icons.hub_outlined,
                    initial: nextChain,
                    onChanged: (value) => nextChain = value.trim(),
                    validator: (value) =>
                        partnerChainIdError(widget.partner, value ?? ''),
                  ),
                  _field(
                    key: 'partner-restaurant',
                    label: isMigros ? 'Restoran ID' : 'Platform Vendor ID',
                    icon: Icons.storefront_outlined,
                    initial: nextRestaurant,
                    onChanged: (value) => nextRestaurant = value.trim(),
                    validator: (value) =>
                        partnerRestaurantIdError(widget.partner, value ?? ''),
                  ),
                  _field(
                    key: 'partner-key',
                    label: isMigros ? 'API Key' : 'POS Kullanıcı Adı',
                    icon: Icons.vpn_key_outlined,
                    hidden: true,
                    onChanged: (value) => key = value.trim(),
                  ),
                  if (!isMigros) ...[
                    _field(
                      key: 'partner-password',
                      label: 'POS Parolası',
                      icon: Icons.lock_outline,
                      hidden: true,
                      onChanged: (value) => secret = value.trim(),
                    ),
                    _field(
                      key: 'partner-webhook-secret',
                      label: 'Secret (gelen siparişleri doğrular)',
                      icon: Icons.shield_outlined,
                      hidden: true,
                      onChanged: (value) => webhookSecret = value.trim(),
                    ),
                  ],
                  TextFormField(
                    initialValue: nextAddress,
                    onChanged: (value) => nextAddress = value.trim(),
                    validator: (value) {
                      final address = (value ?? '').trim();
                      return address.isNotEmpty &&
                              partnerApiBase(widget.partner, address) == null
                          ? PartnerCheckResult.addressInvalid.message
                          : null;
                    },
                    keyboardType: TextInputType.url,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'POS API Adresi (bağlantı testi için)',
                      hintText: 'https://…',
                      helperText: isMigros
                          ? 'Migros’un entegrasyon için verdiği API adresi'
                          : 'Delivery Hero’nun verdiği adres. İçinde “.stg.” olan adres test ortamıdır.',
                      helperMaxLines: 2,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(ctx, true);
            },
            child: const Text('Güvenli Kaydet'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final stored = await vault.load();
      // A key from the old form is never carried into a verified record.
      final previous = partnerRecordCurrent(stored) ? stored! : <String, dynamic>{};
      final nextKey = key.isNotEmpty ? key : '${previous['apiKey'] ?? ''}';
      final nextSecret = secret.isNotEmpty
          ? secret
          : '${previous['apiSecret'] ?? ''}';
      if (nextKey.isEmpty || (!isMigros && nextSecret.isEmpty)) {
        if (mounted) {
          setState(
            () => message = isMigros
                ? 'Migros restoran API Key gerekli.'
                : 'POS kullanıcı adı ve parolası gerekli.',
          );
        }
        return;
      }
      await vault.save({
        'restaurantId': nextRestaurant,
        'chainId': nextChain,
        'apiKey': nextKey,
        'apiSecret': nextSecret,
        if (!isMigros)
          'webhookSecret': webhookSecret.isNotEmpty
              ? webhookSecret
              : '${previous['webhookSecret'] ?? ''}',
        'formVersion': partnerFormVersion,
        'apiBase': nextAddress,
      });
      if (mounted) {
        setState(() {
          saved = true;
          stale = false;
          restaurantId = nextRestaurant;
          chainId = nextChain;
          apiBase = nextAddress;
          checkResult = null;
          message = 'API bilgileri şifreli kaydedildi.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message = 'API bilgileri güvenli şekilde kaydedilemedi.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _testConnection() async {
    if (busy) return;
    setState(() {
      busy = checking = true;
      checkResult = null;
      message = '';
    });
    try {
      final result = nohutTestBuild
          ? PartnerCheckResult.testBuild
          : await checkPartnerConnection(widget.partner, await vault.load());
      if (mounted) setState(() => checkResult = result);
    } catch (_) {
      if (mounted) {
        setState(() => message = 'Windows güvenli kasası okunamadı.');
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = checking = false;
        });
      }
    }
  }

  Future<void> _remove() async {
    if (busy) return;
    final confirmed = await askNotice(context,
      '${widget.partner.label} bağlantı bilgilerini sil?',
      'Kaydedilen API anahtarları bu bilgisayardan silinir.',
      confirm: 'Sil', tone: NoticeTone.danger);
    if (!confirmed || !mounted) return;
    setState(() => busy = true);
    try {
      await vault.clear();
      if (mounted) {
        setState(() {
          saved = false;
          stale = false;
          restaurantId = '';
          chainId = '';
          apiBase = '';
          checkResult = null;
          message = 'Kaydedilen bilgiler silindi.';
        });
      }
    } catch (_) {
      if (mounted) setState(() => message = 'Silme başarısız.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _field({
    required String key,
    required String label,
    required IconData icon,
    required ValueChanged<String> onChanged,
    String? initial,
    FormFieldValidator<String>? validator,
    bool hidden = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      key: ValueKey(key),
      initialValue: initial,
      onChanged: onChanged,
      validator: validator,
      obscureText: hidden,
      enableSuggestions: false,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: label,
        // Never shows the stored value, only that there is one.
        helperText: hidden && saved ? 'Boş bırakırsanız kayıtlı değer kalır.' : null,
        prefixIcon: Icon(icon),
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NohutCardHead(widget.partner.label,
            icon: saved ? Icons.lock_outline : Icons.link_off_outlined,
            subtitle: [
              saved ? 'API bilgileri şifreli kayıtlı'
                : busy ? 'API bilgileri okunuyor…' : 'API bilgileri kayıtlı değil',
              if (chainId.isNotEmpty) '${isMigros ? 'Zincir ID' : 'Chain Code'}: $chainId',
              if (restaurantId.isNotEmpty) '${isMigros ? 'Restoran ID' : 'Vendor ID'}: $restaurantId',
              if (partnerTestAddress(apiBase)) 'Test ortamı',
            ].join(' · ')),
          if (stale) ...[
            const SizedBox(height: 10),
            NohutNote(PartnerCheckResult.reentryNeeded.message, tone: NoticeTone.warning),
          ],
          if (message.isNotEmpty) ...[
            const SizedBox(height: 10),
            NohutNote(message, tone: noticeToneOf(message)),
          ],
          if (checkResult case final result?) ...[
            const SizedBox(height: 10),
            Semantics(liveRegion: true, child: NohutNote(result.message,
              tone: result.connected ? NoticeTone.success
                : result.passed.isNotEmpty && result.failed == null ? NoticeTone.info
                : NoticeTone.warning)),
          ],
          const SizedBox(height: 10),
          for (final stage in PartnerStage.values)
            LedgerLine(
              key: ValueKey('partner-stage-${stage.name}'),
              label: stage.label,
              rule: stage != PartnerStage.values.last,
              trailing: switch (checkResult?.stage(stage) ?? PartnerStageState.unknown) {
                PartnerStageState.ok => const LedgerStatus('Doğrulandı', NohutBrand.success),
                PartnerStageState.failed => const LedgerStatus('Olmadı', NohutBrand.danger),
                PartnerStageState.unknown => const LedgerStatus('Doğrulanmadı', NohutBrand.muted),
              },
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: busy ? null : _configure,
                icon: const Icon(Icons.key_outlined, size: 16),
                label: Text(
                  saved ? 'Bilgileri Düzenle' : 'API Bilgilerini Kaydet',
                ),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : _testConnection,
                icon: checking
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.fact_check_outlined, size: 16),
                label: Text(checking ? 'Test ediliyor…' : 'Bağlantıyı Test Et'),
              ),
              OutlinedButton.icon(
                onPressed: () => openExternalPage(context, widget.portalUrl),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Partner Paneli'),
              ),
              if (widget.documentationUrl != null)
                TextButton.icon(
                  onPressed: () =>
                      openExternalPage(context, widget.documentationUrl!),
                  icon: const Icon(Icons.menu_book_outlined, size: 16),
                  label: const Text('API Dokümanı'),
                ),
              if (saved || stale)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: NohutBrand.danger),
                  onPressed: busy ? null : _remove,
                  child: const Text('Anahtarları Sil'),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
