/// Owner-confirmed UI for an existing staff cloud invitation. No network
/// implementation or production enablement lives in this widget.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'agent_provisioning.dart';
import 'cloud_account_link_plan.dart';

typedef StaffCloudInviteIssuer = Future<({String code, DateTime expiresAt})> Function({
  required CloudAccountLinkPlan plan,
  required CloudAccountLinkPlan Function() revalidate,
  required String email,
  required String password,
  required String totpCode,
});

Future<void> showStaffCloudInviteDialog(BuildContext context, {
  required CloudAccountLinkPlan plan,
  required CloudAccountLinkPlan Function() revalidate,
  required StaffCloudInviteIssuer issue,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => StaffCloudInviteDialog(plan: plan, revalidate: revalidate, issue: issue),
);

class StaffCloudInviteDialog extends StatefulWidget {
  const StaffCloudInviteDialog({super.key, required this.plan,
    required this.revalidate, required this.issue});
  final CloudAccountLinkPlan plan;
  final CloudAccountLinkPlan Function() revalidate;
  final StaffCloudInviteIssuer issue;

  @override
  State<StaffCloudInviteDialog> createState() => _StaffCloudInviteDialogState();
}

class _StaffCloudInviteDialogState extends State<StaffCloudInviteDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _totp = TextEditingController();
  bool _confirmed = false, _busy = false, _attempted = false;
  String? _error;
  ({String code, DateTime expiresAt})? _receipt;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _totp.dispose();
    _receipt = null;
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _attempted || !_confirmed) return;
    final email = _email.text.trim(), password = _password.text, totp = _totp.text.trim();
    if (email.isEmpty || password.isEmpty || !RegExp(r'^[0-9]{6}$').hasMatch(totp)) {
      setState(() => _error = 'Sahip e-postası, şifre ve 6 haneli doğrulama kodu gerekli.');
      return;
    }
    setState(() { _busy = true; _attempted = true; _error = null; });
    _email.clear();
    _password.clear();
    _totp.clear();
    FocusScope.of(context).unfocus();
    try {
      final receipt = await widget.issue(plan: widget.plan, revalidate: widget.revalidate,
        email: email, password: password, totpCode: totp);
      if (!mounted) return;
      if (!RegExp(r'^[A-Z0-9]{6}$').hasMatch(receipt.code) ||
          !receipt.expiresAt.isAfter(DateTime.now().toUtc())) {
        throw const ProvisioningException('cloud_invite_outcome_unknown');
      }
      setState(() => _receipt = receipt);
    } catch (e) {
      if (!mounted) return;
      // Never render arbitrary exception text; it may contain a secret.
      final message = e is CloudAccountLinkException
        ? 'Personel veya yetkiler değişti. Ön kontrolü yeniden yapın.'
        : e is ProvisioningException
          ? provisioningMessage(e)
          : 'Davet sonucu doğrulanamadı.';
      setState(() => _error = '$message Yeni davet oluşturmadan önce durumu doğrulayın.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final receipt = _receipt;
    return PopScope(canPop: !_busy, child: AlertDialog(
      title: const Text('Bulut Aktivasyon Kodu Oluştur'),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Bulut kullanıcı adı: ${widget.plan.cloudUsername}'),
          Text('Personel ID: ${widget.plan.employeeId} · Rol: ${widget.plan.role}'),
          Text('${widget.plan.grants.length} mevcut yetki korunacak.'),
          const SizedBox(height: 12),
          if (receipt != null) ...[
            const Text('Kod yalnızca şimdi gösterilir. Yalnızca ilgili personele güvenli biçimde iletin.'),
            SelectableText(receipt.code, key: const ValueKey('cloud-invite-code'),
              style: Theme.of(context).textTheme.headlineMedium),
            Text('Son geçerlilik (yerel saat): ${receipt.expiresAt.toLocal().toString().split('.').first}'),
          ] else if (!_attempted) ...[
            const Text('Sahip doğrulaması (bulut hesabı). Yerel PIN ve cihazlar değişmez.'),
            TextField(key: const ValueKey('cloud-owner-email'), controller: _email,
              autocorrect: false, enableSuggestions: false, keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Sahip e-posta adresi')),
            TextField(key: const ValueKey('cloud-owner-password'), controller: _password,
              obscureText: true, autocorrect: false, enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Şifre')),
            TextField(key: const ValueKey('cloud-owner-totp'), controller: _totp,
              obscureText: true, autocorrect: false, enableSuggestions: false,
              keyboardType: TextInputType.number, maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: '6 haneli MFA kodu')),
            CheckboxListTile(key: const ValueKey('cloud-invite-confirm'), contentPadding: EdgeInsets.zero,
              value: _confirmed, title: const Text('Bu personele tek kullanımlık bulut daveti oluşturmayı onaylıyorum.'),
              onChanged: (v) => setState(() => _confirmed = v == true)),
          ],
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!, key: const ValueKey('cloud-invite-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ))),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(_attempted ? 'Kapat' : 'Vazgeç')),
        if (!_attempted) FilledButton(key: const ValueKey('cloud-invite-submit'),
          onPressed: _confirmed && !_busy ? _submit : null,
          child: const Text('Kodu oluştur')),
      ],
    ));
  }
}
