// Test-only web entrypoint. Never use for a release build.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:nohut_personel/home.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/reservations_page.dart';
import 'package:nohut_personel/style.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SemanticsBinding.instance.ensureSemantics();
  final c = PersonelController(NohutApi(), StaffNotifications())
    ..online = false
    ..revision = 1
    ..state = {
      'employees': <dynamic>[],
      'localMenu': [{'id': 1, 'name': 'Örnek Falafel Dürüm', 'price': 150, 'active': true}],
      'orders': <dynamic>[],
      'reservations': [
        {'id': 'test-1', 'ref': 'NF-TEST', 'status': 'confirmed',
          'start': DateTime.now().toUtc().add(const Duration(days: 1)).toIso8601String(),
          'party': 2, 'tables': [1], 'name': 'Örnek Misafir', 'source': 'Telefon'},
      ],
    };
  final params = Uri.base.queryParameters;
  runApp(MaterialApp(
    title: 'ÖRNEK VERİ — QA',
    theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
    themeMode: params['theme'] == 'dark' ? ThemeMode.dark : ThemeMode.light,
    home: params['screen'] == 'reservation'
      ? ReservationsPage(c: c, staffId: () => 1)
      : StaffHome(controller: c, onUnpair: () {}),
  ));
}
