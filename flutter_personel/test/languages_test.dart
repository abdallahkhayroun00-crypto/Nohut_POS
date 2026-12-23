// The app in Turkish, English, French and Arabic (owner 2026-12-22).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/app_lang.dart';
import 'package:nohut_personel/app_prefs.dart';
import 'package:nohut_personel/l10n.dart';
import 'package:nohut_personel/models.dart';
import 'package:nohut_personel/tr.dart' as t;
import 'package:nohut_personel/tr.dart' show AppLang, appLang, tr;

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() { appLang.value = AppLang.tr; langChosen.value = true; });

  test('sentences, values, dates and percentages; names and dishes stay', () {
    expect(tr('Sipariş Al'), 'Sipariş Al');
    expect(tr('Merhaba, Deniz', AppLang.fr), 'Bonjour, Deniz');
    expect(tr('Pzt 21 Ara – Paz 27 Ara', AppLang.en), 'Mon 21 Dec – Sun 27 Dec');
    expect(tr('Trendyol Go · Yeni sipariş 12', AppLang.en), 'Trendyol Go · New order 12');
    expect(tr('Falafel Dürüm', AppLang.ar), 'Falafel Dürüm');
    expect(tr('Öğrenci Menüsü', AppLang.ar), 'Öğrenci Menüsü');
    expect(tr('%20', AppLang.en), '20%');
    expect(tr('%20'), '%20');
    expect(tr('Açık¦tema'), 'Açık');
    expect(tr('Açık¦tema', AppLang.en), 'Light');
    expect(tr('Açık', AppLang.en), 'Open');
    expect(tr('English¦', AppLang.ar), 'English');
  });

  test('what Nohut POS answers is translated too', () {
    expect(tr('Komutun süresi doldu; yeniden deneyin.', AppLang.fr), 'La demande a expiré ; réessayez.');
    for (final l in const [AppLang.en, AppLang.fr, AppLang.ar]) {
      expect(tr('Komutun süresi doldu; yeniden deneyin. Tekrar girin.', l), isNot(contains('Komutun')));
    }
  });

  test('one and many', () {
    expect(tr('1 sipariş', AppLang.en), '1 order');
    expect(tr('2 sipariş', AppLang.en), '2 orders');
    expect(tr('1 sipariş', AppLang.fr), '1 commande');
    expect(tr('6 sipariş', AppLang.ar), '6 طلبات');
    expect(tr('24 sipariş', AppLang.ar), '24 طلب');
  });

  test('every row keeps its values and uses the digits 0-9', () {
    String holes(String s) => (RegExp(r'\{\d+\}').allMatches(s).map((m) => m[0]!).toList()..sort()).join();
    for (final e in l10n.entries) {
      for (final v in [e.value.$1, e.value.$2, e.value.$3]) {
        expect(holes(v), holes(e.key), reason: e.key);
        expect(v, isNot(matches(RegExp('[٠-٩]'))), reason: e.key);
        expect(v.trim(), isNotEmpty, reason: e.key);
      }
    }
  });

  test('a new text on a screen has its row in l10n.dart', () {
    final literal = RegExp(r"(?:\bText\(|tooltip:|labelText:|hintText:|helperText:|label:|title:|subtitle:|detail\()\s*(?:const )?(?:Text\()?'((?:[^'\\$]|\\')+)'(?=\s*[,)])");
    // Names, brands and samples that are the same in every language.
    const same = {'Nohut', 'Nohut Falafel', 'Nohut POS', 'IBAN', 'QR', 'PIN', 'Trendyol Go', 'Yemeksepeti', 'Migros Yemek', 'WhatsApp', 'Instagram', 'TGO', 'Nohut Personel', 'http://192.168.1.10:8787'};
    final missing = <String>{};
    for (final f in Directory('lib').listSync().whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.endsWith('l10n.dart')) continue;
      for (final m in literal.allMatches(f.readAsStringSync())) {
        final s = m[1]!.replaceAll(r"\'", "'");
        if (s.contains('¦') || same.contains(s) || !RegExp('[A-Za-zÇĞİÖŞÜçğıöşü]{2}').hasMatch(s)) continue;
        t.untranslated = {};
        tr(s, AppLang.fr);
        if (t.untranslated!.isNotEmpty) missing.add('${f.path}: $s');
      }
    }
    t.untranslated = null;
    expect(missing, isEmpty);
  });

  test('the news of the last version can be read in every language', () {
    final last = File('assets/yenilikler.txt').readAsStringSync().trim().split(RegExp(r'\n\s*\n')).first.split('\n').skip(1);
    expect(last, isNotEmpty);
    for (final line in last) {
      for (final l in [AppLang.en, AppLang.fr, AppLang.ar]) { expect(tr(line, l), isNot(line)); }
    }
  });

  test('a porsiyon says what is on it, a dürüm how many falafel, the rest nothing', () {
    expect(cardText({'id': 9, 'category': 'plate', 'description': {'tr': '4 falafel, humus'}}), '4 falafel, humus');
    expect(cardText({'id': 51, 'category': 'wrap', 'description': {'tr': 'Marul, domates'}}), '4 falafel');
    expect(cardText({'id': 0, 'category': 'wrap'}), '4 falafel');
    expect(cardText({'id': 55, 'category': 'wrap'}), '5 falafel');
    expect(cardText({'id': 77, 'category': 'wrap', 'description': {'tr': 'Marul'}}), '');
    expect(cardText({'id': 56, 'category': 'drink', 'description': {'tr': 'Çay'}}), '');
  });

  Future<void> start(WidgetTester w, List<String?> saved, {String? cloud}) async {
    final loaded = loadAppLang();
    await w.pumpWidget(NohutMaterialApp(title: 'x', home: const Scaffold(body: t.Text('Ana Sayfa')), languageServer: ([l]) async {
      if (l != null) saved.add(l);
      return l ?? cloud;
    }));
    await loaded;
    await w.pumpAndSettle();
  }

  testWidgets('first start: the pop-up, one tap to choose, saved for the person', (w) async {
    final saved = <String?>[];
    langChosen.value = false;
    await start(w, saved);
    await w.tap(find.byKey(const ValueKey('lang-ar')));
    await w.pumpAndSettle();
    await w.tap(find.byKey(const ValueKey('lang-ok')));
    await w.pumpAndSettle();
    expect(find.byType(LanguageDialog), findsNothing);
    expect(appLang.value, AppLang.ar);
    expect(saved, ['ar']);
    expect(find.text('الرئيسية'), findsOneWidget);
    expect(Directionality.of(w.element(find.text('الرئيسية'))), TextDirection.rtl);
    expect(await const FlutterSecureStorage().read(key: 'app_lang'), 'ar');
  });

  testWidgets('a new phone takes the language the person already chose', (w) async {
    final saved = <String?>[];
    langChosen.value = false;
    await start(w, saved, cloud: 'fr');
    expect(find.byType(LanguageDialog), findsNothing);
    expect((appLang.value, saved.isEmpty), (AppLang.fr, true));
    expect(find.text('Accueil'), findsOneWidget);
  });

  testWidgets('"Daha sonra" keeps Turkish and asks again at the next start', (w) async {
    final saved = <String?>[];
    langChosen.value = false;
    await start(w, saved);
    await w.tap(find.byKey(const ValueKey('lang-later')));
    await w.pumpAndSettle();
    expect((appLang.value, saved.isEmpty), (AppLang.tr, true));
    await w.pumpWidget(const SizedBox());
    langChosen.value = false;
    await start(w, saved);
    expect(find.byType(LanguageDialog), findsOneWidget);
  });
}
