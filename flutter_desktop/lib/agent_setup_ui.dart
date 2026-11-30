/// One-time owner-authorised setup card (Ayarlar › Bulut & Senkronizasyon).
/// Not a POS login: shown only while this PC has no cloud agent credentials.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'agent_provisioning.dart';
import 'windows_agent_setup.dart';
import 'windows_vault.dart';

/// Public project values injected at build time (never a privileged key).
const nohutSupabaseUrl = String.fromEnvironment('NOHUT_SUPABASE_URL');
const nohutSupabasePublishableKey = String.fromEnvironment('NOHUT_SUPABASE_PUBLISHABLE_KEY');

/// Keeps the half-finished registration's device id next to the vault.
class FileProvisioningState implements ProvisioningState {
  FileProvisioningState(this.file);
  final File file;
  @override
  Future<String?> deviceId() async {
    try {
      final t = (await file.readAsString()).trim();
      return t.isEmpty ? null : t;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> saveDeviceId(String id) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(id, flush: true);
  }
}

typedef ProvisionAction = Future<void> Function(String bundle, String email, String password, String totp);

/// Production wiring around the DPAPI vault file.
ProvisionAction productionProvisioning(File vaultFile) => (bundle, email, password, totp) async {
  final b = SetupBundle.parse(bundle, defaultUrl: nohutSupabaseUrl, defaultKey: nohutSupabasePublishableKey);
  await AgentProvisioner(
    secrets: WindowsAgentSecrets(WindowsVault(vaultFile)),
    state: FileProvisioningState(File('${vaultFile.path}.device')),
  ).provision(bundle: b, email: email, password: password, totpCode: totp);
};

class AgentSetupCard extends StatefulWidget {
  const AgentSetupCard({super.key, required this.provision, required this.onDone});
  final ProvisionAction provision;
  final VoidCallback onDone;
  @override
  State<AgentSetupCard> createState() => _AgentSetupCardState();
}

class _AgentSetupCardState extends State<AgentSetupCard> {
  final bundle = TextEditingController(), email = TextEditingController(),
      password = TextEditingController(), totp = TextEditingController();
  bool busy = false;
  String error = '', mfaStatus = '';

  @override
  void dispose() {
    for (final c in [bundle, email, password, totp]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run() async {
    setState(() { busy = true; error = ''; });
    try {
      await widget.provision(bundle.text, email.text, password.text, totp.text);
      password.clear();
      totp.clear();
      bundle.clear();
      widget.onDone();
    } on Object catch (e) {
      if (mounted) setState(() => error = provisioningMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String?> _promptCloudCode(String uri) async {
    if (!mounted) return null;
    final code = TextEditingController();
    try {
      return await showDialog<String>(context: context, barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
        title: const Text('Bulut için iki adımlı doğrulama'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Bu kod yerel POS doğrulamasından ayrıdır. İşletme sahibi kendi '
              'Authenticator uygulaması ile QR kodunu okutsun. QR kodunu paylaşmayın.'),
          SizedBox(width: 200, height: 200,
              child: QrImageView(data: uri, backgroundColor: Colors.white)),
          TextField(controller: code, keyboardType: TextInputType.number,
              maxLength: 6, obscureText: true, enableSuggestions: false, autocorrect: false,
              decoration: const InputDecoration(labelText: 'Doğrulama kodu (6 hane)')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Vazgeç')),
          FilledButton(onPressed: () {
            final value = code.text.trim();
            if (RegExp(r'^[0-9]{6}
    Widget field(String key, String label, TextEditingController c, {bool secret = false, int lines = 1}) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(key: ValueKey(key), controller: c, obscureText: secret, minLines: lines, maxLines: lines,
        enableSuggestions: false, autocorrect: false, decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())));
    return Card(key: const ValueKey('agent-setup'), child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Bulut kurulumu (yalnızca bir kez)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 4),
      const Text('İşletme sahibi bu bilgisayarı buluta bir kez yetkilendirir. Şifre ve doğrulama kodu saklanmaz; '
          'sonrasında senkronizasyon tek tuşla, ek giriş istemeden çalışır.'),
      const SizedBox(height: 12),
      field('setup-bundle', 'Kurulum paketi', bundle, lines: 3),
      field('setup-email', 'Sahip e-postası', email),
      field('setup-password', 'Şifre', password, secret: true),
      if (nohutSupabaseUrl.isNotEmpty && nohutSupabasePublishableKey.isNotEmpty)
        OutlinedButton.icon(key: const ValueKey('setup-enroll-cloud-mfa'),
          onPressed: busy ? null : _enrollCloudMfa,
          icon: const Icon(Icons.security), label: const Text('Bulut doğrulamasını kur')),
      if (mfaStatus.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(mfaStatus)),
      field('setup-totp', 'Doğrulama kodu (6 hane)', totp),
      if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8),
        child: Text(error, key: const ValueKey('setup-error'), style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w700))),
      FilledButton.icon(key: const ValueKey('setup-run'), onPressed: busy ? null : _run,
        icon: const Icon(Icons.verified_user_outlined), label: Text(busy ? 'Kuruluyor…' : 'Bu bilgisayarı yetkilendir')),
    ])));
  }
}
).hasMatch(value)) Navigator.pop(dialogContext, value);
          }, child: const Text('Doğrula')),
        ],
      ));
    } finally {
      code.clear();
      code.dispose();
    }
  }

  Future<void> _enrollCloudMfa() async {
    setState(() { busy = true; error = ''; mfaStatus = ''; });
    // Enrollment is independent of the bootstrap ticket. Never trust a
    // pasted bundle's URL for sending the owner's email/password.
    final provisioner = AgentProvisioner(
      secrets: WindowsAgentSecrets(WindowsVault(File('unused'))),
      state: FileProvisioningState(File('unused')),
    );
    try {
      final created = await provisioner.enrollOwnerTotp(
          base: Uri.parse(nohutSupabaseUrl),
          publishableKey: nohutSupabasePublishableKey,
          email: email.text, password: password.text, promptCode: _promptCloudCode);
      if (mounted) setState(() => mfaStatus = created
          ? 'Bulut doğrulaması etkinleştirildi. Kurulum paketi alın; yeni kodla devam edin.'
          : 'Bu hesabın bulut doğrulaması zaten etkin. Kurulum paketi alın.');
    } on Object catch (e) {
      if (mounted) setState(() => error = provisioningMessage(e));
    } finally {
      provisioner.close();
      if (mounted) {
        password.clear();
        totp.clear();
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget field(String key, String label, TextEditingController c, {bool secret = false, int lines = 1}) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(key: ValueKey(key), controller: c, obscureText: secret, minLines: lines, maxLines: lines,
        enableSuggestions: false, autocorrect: false, decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())));
    return Card(key: const ValueKey('agent-setup'), child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Bulut kurulumu (yalnızca bir kez)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 4),
      const Text('İşletme sahibi bu bilgisayarı buluta bir kez yetkilendirir. Şifre ve doğrulama kodu saklanmaz; '
          'sonrasında senkronizasyon tek tuşla, ek giriş istemeden çalışır.'),
      const SizedBox(height: 12),
      field('setup-bundle', 'Kurulum paketi', bundle, lines: 3),
      field('setup-email', 'Sahip e-postası', email),
      field('setup-password', 'Şifre', password, secret: true),
      field('setup-totp', 'Doğrulama kodu (6 hane)', totp),
      if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8),
        child: Text(error, key: const ValueKey('setup-error'), style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w700))),
      FilledButton.icon(key: const ValueKey('setup-run'), onPressed: busy ? null : _run,
        icon: const Icon(Icons.verified_user_outlined), label: Text(busy ? 'Kuruluyor…' : 'Bu bilgisayarı yetkilendir')),
    ])));
  }
}
