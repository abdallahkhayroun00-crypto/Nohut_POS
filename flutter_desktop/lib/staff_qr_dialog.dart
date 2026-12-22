import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'brand.dart';
import 'local_accounts.dart';
import 'pos_logic.dart';

/// "Personel QR" (owner 2026-12-22): the restaurant website for staff in one
/// window: scan, then username + PIN. A person without a PIN gets one here.
class StaffQrDialog extends StatefulWidget {
  const StaffQrDialog({super.key, required this.auth, required this.employees, required this.url,
    required this.ready, this.onOpenAccounts});
  final LocalAuth auth;
  final List<Json> employees;
  final String url;

  /// The website is running and this PC has a Wi-Fi / network address.
  final bool ready;
  final VoidCallback? onOpenAccounts;

  @override
  State<StaffQrDialog> createState() => _StaffQrDialogState();
}

class _StaffQrDialogState extends State<StaffQrDialog> {
  String? message;
  bool error = false;

  Json? _account(Object? employeeId) =>
      widget.auth.users().where((u) => u['employeeId'] == employeeId).firstOrNull;

  Future<void> _givePin(Json employee, Json? account) async {
    final pin = TextEditingController(), name = TextEditingController(
      text: '${account?['username'] ?? widget.auth.suggestUsername('${employee['name']}', {
        for (final u in widget.auth.users()) '${u['username']}'.toLowerCase()})}');
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: Text('${employee['name']} · PIN'),
      content: SizedBox(width: 340, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const ValueKey('staff-qr-name'), controller: name, enabled: account == null,
          onChanged: (_) => set(() {}),
          decoration: const InputDecoration(labelText: 'Kullanıcı adı')),
        const SizedBox(height: 10),
        TextField(key: const ValueKey('staff-qr-pin'), controller: pin, autofocus: true, maxLength: 5,
          keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (_) => set(() {}),
          decoration: const InputDecoration(labelText: 'Yeni PIN (5 rakam)', counterText: '')),
        if (account != null) const Padding(padding: EdgeInsets.only(top: 8),
          child: Text('Eski PIN geçersiz olur ve bu sitedeki açık oturumları kapanır.',
            style: TextStyle(fontSize: 12.5, color: NohutBrand.muted))),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('staff-qr-save'),
          onPressed: pin.text.length == 5 && name.text.trim().length >= 3 ? () => Navigator.pop(c, true) : null,
          child: const Text('Kaydet')),
      ],
    )));
    if (ok != true) return;
    try {
      if (account == null) {
        await widget.auth.createUser(username: name.text, password: pin.text, role: 'Personel',
          employeeId: employee['id'] as int, actor: 'windows');
      } else {
        await widget.auth.resetPassword(account['userId'] as String, pin.text, actor: 'windows');
      }
      message = '${employee['name']} artık “${name.text.trim()}” ve yeni PIN ile girebilir.';
      error = false;
    } on LocalAuthException catch (e) {
      message = e.code == 'owner_first'
          ? 'Bu bilgisayarda önce işletme sahibi hesabı açılmalı: Personel › Hesaplar & Yetkiler.'
          : e.message.isNotEmpty ? e.message : 'PIN kaydedilemedi (${e.code}).';
      error = true;
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final staff = [for (final e in widget.employees) if (e['active'] == true && e['id'] is int) e];
    final qr = Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xffDCE7DA))),
        child: widget.ready
            ? QrImageView(key: const ValueKey('staff-qr-code'), data: widget.url, size: 220)
            : const SizedBox(width: 220, height: 220, child: Center(child: Text(
                'Bu bilgisayar ağa bağlı değil.\nWi-Fi veya kabloyu bağlayın.', textAlign: TextAlign.center))),
      ),
      const SizedBox(height: 10),
      if (widget.ready) SelectableText(widget.url, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
      if (widget.ready) TextButton.icon(
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: widget.url));
          if (mounted) setState(() { message = 'Bağlantı kopyalandı.'; error = false; });
        },
        icon: const Icon(Icons.copy, size: 18), label: const Text('Bağlantıyı Kopyala')),
      const SizedBox(width: 240, child: Text('Telefon bu bilgisayarla aynı Wi-Fi’de olmalı.',
        textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: NohutBrand.muted))),
    ]);
    final people = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('1. QR kodunu okutun\n2. Kullanıcı adı ve PIN ile girin', style: TextStyle(height: 1.6, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      const Text('Personel, Nohut uygulamasındaki PIN’iyle de girebilir (internet varken).',
        style: TextStyle(fontSize: 12.5, color: NohutBrand.muted)),
      const Divider(height: 24),
      if (staff.isEmpty) const Text('Kayıtlı personel yok. Personel bölümünden ekleyin.'),
      for (final e in staff) Builder(builder: (context) {
        final a = _account(e['id']);
        final manager = a != null && (a['isOwner'] == true || a['role'] != 'Personel');
        return Padding(
          key: ValueKey('staff-qr-${e['id']}'),
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${e['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(a == null ? 'PIN yok' : a['active'] != true ? '${a['username']} · kapalı'
                  : a['activation'] != null ? '${a['username']} · PIN henüz belirlenmedi' : '${a['username']}',
                style: TextStyle(fontSize: 12.5, color: a == null ? const Color(0xff8A6516) : NohutBrand.muted)),
            ])),
            if (manager) const Tooltip(message: 'Yönetici PIN’i Personel › Hesaplar & Yetkiler’den değişir.',
              child: Text('Yönetici', style: TextStyle(color: NohutBrand.muted)))
            else if (a?['active'] != false)
              OutlinedButton(key: ValueKey('staff-qr-give-${e['id']}'), onPressed: () => _givePin(e, a),
                child: Text(a == null ? 'PIN Ver' : 'Yeni PIN')),
          ]),
        );
      }),
      if (message != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(message!,
        key: const ValueKey('staff-qr-message'),
        style: TextStyle(fontWeight: FontWeight.w700, color: error ? const Color(0xffB3261E) : NohutBrand.green))),
    ]);
    return AlertDialog(
      title: const Text('Personel QR · Restoran Sitesi'),
      content: SizedBox(width: 680, child: SingleChildScrollView(child: LayoutBuilder(builder: (context, box) =>
        box.maxWidth < 560
          ? Column(children: [qr, const SizedBox(height: 16), people])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [qr, const SizedBox(width: 24), Expanded(child: people)])))),
      actions: [
        if (widget.onOpenAccounts != null)
          TextButton(onPressed: () { Navigator.pop(context); widget.onOpenAccounts!(); }, child: const Text('Tüm Kullanıcılar')),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat')),
      ],
    );
  }
}
