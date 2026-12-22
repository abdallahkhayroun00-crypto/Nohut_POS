/// Bilgilerim on the POS (owner 2026-12-22): what each person wrote on their
/// phone (birthday, phone, e-mail, IBAN, photo link). Read from the cloud and
/// kept in memory only; the POS never saves or prints it.
library;

import 'package:flutter/material.dart';
import 'package:nohut_core/photo_crop.dart';
import 'package:flutter/services.dart';

import 'pos_logic.dart' show Json;

final staffProfiles = ValueNotifier<Map<int, Json>>(const {});

/// Keeps the last known profiles unless [rows] is a real answer.
void setStaffProfiles(Object? rows) {
  if (rows is! List) return;
  staffProfiles.value = {
    for (final r in rows)
      if (r is Map && r['employeeId'] is int) r['employeeId'] as int: Map<String, dynamic>.from(r),
  };
}

/// Only https links are opened.
String? staffPhotoUrl(Object? employeeId) {
  final url = '${staffProfiles.value[employeeId]?['photoUrl'] ?? ''}';
  return Uri.tryParse(url)?.scheme == 'https' ? url : null;
}

String staffIbanText(Object? iban) =>
    '${iban ?? ''}'.replaceAll(RegExp(r'\s'), '').replaceAllMapped(RegExp(r'.{4}(?=.)'), (m) => '${m[0]} ');

/// [fallback] (the initials) until the linked photo is there, or for good
/// when the link no longer works.
class StaffPhotoCircle extends StatelessWidget {
  const StaffPhotoCircle({super.key, required this.employeeId, required this.size, required this.fallback});
  final Object? employeeId;
  final double size;
  final Widget fallback;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: staffProfiles,
    builder: (context, _, _) {
      final url = staffPhotoUrl(employeeId);
      if (url == null) return fallback;
      final crop = photoCrop(url), at = Alignment(crop.x * 2 - 1, crop.y * 2 - 1);
      return SizedBox(width: size, height: size, child: Stack(fit: StackFit.expand, children: [
        fallback,
        Padding(padding: const EdgeInsets.all(1.5), child: ClipOval(child: Transform.scale(scale: crop.zoom, alignment: at,
            child: Image.network(crop.url, fit: BoxFit.cover, alignment: at,
              cacheWidth: crop.zoom > 1 ? null : (size * 3).round(), errorBuilder: (_, _, _) => const SizedBox.shrink())))),
      ]));
    });
}

class StaffProfileDialog extends StatelessWidget {
  const StaffProfileDialog({super.key, required this.name, required this.employeeId});
  final String name;
  final int employeeId;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: staffProfiles,
    builder: (context, all, _) {
      final p = all[employeeId] ?? const <String, dynamic>{};
      String s(String k) => '${p[k] ?? ''}'.trim();
      final birth = s('birthDate').split('-');
      final lines = <(IconData, String, String, String?)>[
        (Icons.cake_outlined, 'Doğum günü', birth.length == 3 ? birth.reversed.join('.') : '', null),
        (Icons.phone_outlined, 'Telefon', s('phone'), s('phone')),
        (Icons.mail_outline, 'E-posta', s('email'), s('email')),
        (Icons.account_balance_outlined, 'IBAN', staffIbanText(p['iban']), s('iban')),
        (Icons.person_outline, 'IBAN sahibi', s('ibanName'), s('ibanName')),
        (Icons.contact_emergency_outlined, 'Acil durumda', [s('emergencyName'), s('emergencyPhone')].where((x) => x.isNotEmpty).join(' · '), null),
      ].where((l) => l.$3.isNotEmpty).toList();
      return AlertDialog(
        title: Text('$name · Bilgileri'),
        content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (lines.isEmpty) const Text('Henüz bilgi eklemedi. Personel bunları telefonda Ayarlar › Bilgilerim’den yazar.'),
          for (final (icon, label, text, copy) in lines) ListTile(
            contentPadding: EdgeInsets.zero, leading: Icon(icon), title: Text(text), subtitle: Text(label),
            trailing: copy == null ? null : IconButton(
              key: ValueKey('profile-copy-$label'), tooltip: '$label kopyala', icon: const Icon(Icons.copy, size: 18),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: copy));
                if (context.mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$label kopyalandı.')));
                }
              })),
        ]))),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat'))],
      );
    });
}
