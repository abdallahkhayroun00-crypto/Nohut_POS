// Test-only web entrypoint. Never use for a release build.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:nohut_personel/home.dart';
import 'package:nohut_personel/manager_main.dart';
import 'package:nohut_personel/owner_api.dart';
import 'package:nohut_personel/pos_api.dart';
import 'package:nohut_personel/reservations_page.dart';
import 'package:nohut_personel/style.dart';

class _OwnerPreviewApi extends OwnerApi {
  _OwnerPreviewApi() {
    serverId = 'synthetic-ui-audit';
    ownerName = 'Örnek Yönetici';
  }
  @override
  Future<Json?> cachedOverview(String day) async => null;
  @override
  Future<Json> overview(String day) async => {
    'day': day, 'cashCents': 15000, 'cardCents': 23000, 'orderCount': 2,
    'orders': [
      {'source': 'Masa', 'table': 1, 'totalCents': 15000, 'status': 'Ödendi'},
      {'source': 'Gel-Al', 'totalCents': 23000, 'status': 'Teslim edildi'},
    ],
    'hourly': List<int>.filled(24, 0),
  };
  @override
  Future<Json> request(Json payload) async => switch (payload['operation']) {
    'ownerPlatforms' => {'ok': true, 'canToggle': false, 'cards': []},
    'ownerPayroll' => {'rows': []},
    _ => throw const FormatException('Sentetik önizleme: işlem kapalı'),
  };
}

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
  final owner = _OwnerPreviewApi();
  final ownerController = PersonelController(owner, StaffNotifications())
    ..state = c.state
    ..online = false;
  runApp(MaterialApp(
    title: 'ÖRNEK VERİ — QA',
    theme: NohutStyle.theme, darkTheme: NohutStyle.darkTheme,
    themeMode: params['theme'] == 'dark' ? ThemeMode.dark : ThemeMode.light,
    home: params['screen'] == 'reservation'
      ? ReservationsPage(c: c, staffId: () => 1)
      : params['screen'] == 'owner'
        ? OwnerHome(controller: ownerController, api: owner, onUnpair: () {})
        : StaffHome(controller: c, onUnpair: () {}),
  ));
}
