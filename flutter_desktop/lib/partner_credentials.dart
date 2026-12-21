import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as paths;

import 'brand.dart';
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
        saved = details != null && details['apiKey'] != null;
        restaurantId = '${details?['restaurantId'] ?? ''}';
        chainId = '${details?['chainId'] ?? ''}';
        apiBase = '${details?['apiBase'] ?? ''}';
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
                  const Text(
                    'API bilgilerini kaydedin, ardından '
                    'Bağlantıyı Test Et düğmesini kullanın.',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: nextRestaurant,
                    onChanged: (value) => nextRestaurant = value.trim(),
                    validator: (value) => (value ?? '').trim().isEmpty
                        ? 'Restoran / şube kimliği gerekli.'
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Restoran ID / Şube kimliği',
                      prefixIcon: Icon(Icons.storefront_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (isMigros) ...[
                    const SizedBox(height: 10),
                    TextFormField(
                      initialValue: nextChain,
                      onChanged: (value) => nextChain = value.trim(),
                      decoration: const InputDecoration(
                        labelText: 'Zincir ID (varsa)',
                        prefixIcon: Icon(Icons.hub_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 7),
                    const Text(
                      'Migros paneli → Restoran Bilgileri → '
                      'POS Entegrasyonları. Şubeyi ve yetkiyi doğrulayın.',
                      style: TextStyle(fontSize: 11, color: NohutBrand.muted),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextFormField(
                    onChanged: (value) => key = value.trim(),
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: isMigros ? 'API Key' : 'POS Kullanıcı Adı',
                      prefixIcon: const Icon(Icons.vpn_key_outlined),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (!isMigros) ...[
                    const SizedBox(height: 10),
                    TextFormField(
                      onChanged: (value) => secret = value.trim(),
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'POS Parolası',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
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
                          : 'Delivery Hero’nun verdiği Restaurant POS Middleware adresi',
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
      final previous = await vault.load() ?? <String, dynamic>{};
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
        'apiBase': nextAddress,
      });
      if (mounted) {
        setState(() {
          saved = true;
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${widget.partner.label} bağlantı bilgilerini sil?'),
        content: const Text(
          'Kaydedilen API anahtarları bu bilgisayardan silinir.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      await vault.clear();
      if (mounted) {
        setState(() {
          saved = false;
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

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: const Color(0xffFFF3DF),
                child: Icon(
                  saved ? Icons.lock_outline : Icons.link_off_outlined,
                  color: NohutBrand.gold,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.partner.label,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: NohutBrand.green,
                        fontSize: 17,
                      ),
                    ),
                    Text(
                      saved
                          ? 'API bilgileri şifreli kayıtlı'
                          : busy
                          ? 'API bilgileri okunuyor…'
                          : 'API bilgileri kayıtlı değil',
                      style: const TextStyle(
                        color: NohutBrand.muted,
                        fontSize: 12,
                      ),
                    ),
                    if (restaurantId.isNotEmpty)
                      Text(
                        chainId.isEmpty
                            ? 'Restoran: $restaurantId'
                            : 'Restoran: $restaurantId · Zincir: $chainId',
                        style: const TextStyle(fontSize: 12),
                      ),
                  ],
                ),
              ),
              if (busy && !checking)
                const Icon(
                  Icons.hourglass_empty_outlined,
                  color: NohutBrand.muted,
                  size: 20,
                ),
            ],
          ),
          if (message.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(message, style: const TextStyle(fontSize: 12)),
          ],
          if (checkResult case final result?) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  result.verified
                      ? Icons.verified_outlined
                      : Icons.info_outline,
                  size: 18,
                  color: result.verified ? NohutBrand.green : NohutBrand.gold,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      result.message,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
          ],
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
              if (saved)
                TextButton(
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
