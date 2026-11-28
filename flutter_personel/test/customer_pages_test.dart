// Geri Bildirimler / Google İşletme Profili (Personel, read-only).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nohut_personel/customer_pages.dart';
import 'package:nohut_personel/pos_api.dart';

import 'visual/render_harness.dart';

NohutApi api(int status, Map<String, dynamic> body) {
  final a = NohutApi(client: MockClient((r) async => http.Response(jsonEncode(body), status,
      headers: {'content-type': 'application/json; charset=utf-8'})));
  a..host = 'http://192.168.1.5:8787'..token = 'x' * 40..serverId = 'synthetic'..session = 'synthetic';
  return a;
}

void main() {
  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await loadNohutFonts();
  });

  testWidgets('reviews list renders', (t) async {
    await t.pumpWidget(MaterialApp(home: ReviewsPage(api: api(200, {
      'stats': {'count': 1},
      'reviews': [
        {'platform': 'trendyol_go', 'reviewId': 'a', 'createdAt': '2026-11-27T10:00:00Z', 'average': 45,
          'comment': 'Harika falafel', 'products': ['Falafel Dürüm'], 'replyStatus': 'none'},
      ],
    }))));
    await t.pumpAndSettle();
    expect(find.text('Harika falafel'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('403 shows a reason, not data', (t) async {
    await t.pumpWidget(MaterialApp(home: ReviewsPage(api: api(403, {'error': 'forbidden'}))));
    await t.pumpAndSettle();
    expect(find.text('Harika falafel'), findsNothing);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Google not connected does not crash', (t) async {
    await t.pumpWidget(MaterialApp(home: GooglePage(api: api(200, {'connected': false}))));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
