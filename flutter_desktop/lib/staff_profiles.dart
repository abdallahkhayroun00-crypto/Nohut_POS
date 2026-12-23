/// Bilgilerim on the POS (owner 2026-12-22): what each person wrote on their
/// phone (birthday, phone, e-mail, IBAN, photo link). Read from the cloud and
/// kept in memory only; the POS never saves or prints it.
library;

import 'package:flutter/material.dart';
import 'package:nohut_core/photo_crop.dart';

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

/// What each person paid for the shop and has not been given back yet
/// ("Dükkan için aldım" on the phone). For the Mesai Fişi; memory only.
final staffClaims = ValueNotifier<List<Json>>(const []);

void setStaffClaims(Object? rows) {
  if (rows is! List) return;
  staffClaims.value = [
    for (final r in rows)
      if (r is Map && r['employeeId'] is int && r['date'] is String && r['amountCents'] is int)
        Map<String, dynamic>.from(r),
  ];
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
