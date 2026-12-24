// Tarifler: list, checklist, edit, conflict, delete (synthetic recipe).

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_personel/cloud_link.dart';
import 'package:nohut_personel/main.dart';
import 'package:nohut_personel/manager_main.dart';
import 'package:nohut_personel/recipe_amount.dart';
import 'package:nohut_personel/recipe_words.dart';
import 'package:nohut_personel/recipes_page.dart';
import 'package:nohut_personel/style.dart';
import 'package:nohut_personel/tr.dart' show AppLang, appLang;

import 'visual/render_harness.dart';
import 'walkthrough/synthetic_cloud.dart';

const _id = '11111111-1111-4111-8111-111111111101';
Finder k(String key) => find.byKey(ValueKey(key));

Future<void> settle(WidgetTester t, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(loadNohutFonts);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<(SyntheticCloud, CloudLink)> open(WidgetTester t, String role, Widget Function(CloudLink link) app,
      {Size size = const Size(412, 915), bool dark = false}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final cloud = SyntheticCloud();
    final link = cloud.link(role)..pollEvery = Duration.zero;
    await t.runAsync(() => link.login('syn-$role', '47302'));
    await t.pumpWidget(RepaintBoundary(key: shotKey, child: LangApp(key: UniqueKey(), debugShowCheckedModeBanner: false,
        theme: dark ? NohutStyle.darkTheme : NohutStyle.theme, home: app(link))));
    await settle(t);
    return (cloud, link);
  }

  testWidgets('every ingredient is ticked before "Hazırlandı"; ticks survive leaving the page', (t) async {
    final (cloud, _) = await open(t, 'personel', (l) => RecipesPage(link: l));
    await shot(t, 'recipes-list');
    await t.tap(k('recipe-$_id'));
    await settle(t);
    expect(find.text('0 / 3'), findsOneWidget);
    expect(find.text('Üst'), findsOneWidget);
    expect(t.widget<FilledButton>(k('recipe-made')).onPressed, isNull);
    await t.tap(k('recipe-item-0'));
    await t.tap(k('recipe-item-2'));
    await settle(t);
    await shot(t, 'recipes-ticks');
    await t.tap(find.byType(BackButton));
    await settle(t);
    await t.tap(k('recipe-$_id'));
    await settle(t);
    expect(find.text('2 / 3'), findsOneWidget);
    await t.tap(k('recipe-item-1'));
    await settle(t);
    await t.tap(k('recipe-made'));
    await settle(t);
    expect(cloud.recipes[_id]!['madeBy'], 'Test Personel');
    expect(find.text('0 / 3'), findsOneWidget);
    expect(find.textContaining('Son hazırlayan: Test Personel'), findsOneWidget);
  });

  testWidgets('a new recipe with a heading, then an edit', (t) async {
    final (cloud, _) = await open(t, 'yonetici', (l) => RecipesPage(link: l));
    await t.tap(k('recipe-new'));
    await settle(t);
    await t.tap(k('recipe-save'));
    await settle(t);
    expect(find.text('Tarifin adını yazın.'), findsOneWidget);
    await t.enterText(k('recipe-name'), 'Deneme Harcı');
    await t.enterText(k('recipe-text-0'), 'Un');
    // Chosen by taps: 2 → tea spoons, then a half more.
    await t.tap(k('recipe-amount-0'));
    await settle(t);
    await t.tap(k('amount-n-2'));
    await t.tap(k('amount-f-½'));
    await t.tap(k('amount-u-çay kaşığı'));
    await settle(t);
    await shot(t, 'recipes-amount');
    await t.tap(k('amount-ok'));
    await settle(t);
    expect(find.text('2½'), findsOneWidget);
    await t.tap(k('recipe-amount-1'));
    await settle(t);
    await t.ensureVisible(k('amount-u-göz kararı'));
    await settle(t);
    await t.tap(k('amount-u-göz kararı'));
    await t.tap(k('amount-ok'));
    await settle(t);
    await t.tap(k('recipe-save'));
    await settle(t);
    expect(find.textContaining('malzeme adı da yazın'), findsOneWidget);
    await t.tap(k('recipe-amount-1'));
    await settle(t);
    await t.tap(k('amount-none'));
    await settle(t);
    await t.tap(k('recipe-add-title'));
    await settle(t);
    await t.enterText(k('recipe-text-3'), 'Üst');
    await t.tap(k('recipe-add'));
    await settle(t);
    await t.enterText(k('recipe-text-4'), 'Susam');
    await settle(t);
    await shot(t, 'recipes-edit');
    await t.tap(k('recipe-save'));
    await settle(t);
    final made = cloud.recipes.values.last;
    expect(made['items'], [{'text': 'Un', 'amount': '2½ çay kaşığı'}, {'text': 'Susam', 'part': 'Üst'}]);
    expect(find.text('Deneme Harcı'), findsOneWidget);
    await t.tap(k('recipe-${made['id']}'));
    await settle(t);
    await t.tap(k('recipe-edit'));
    await settle(t);
    await t.tap(k('recipe-remove-0'));
    await settle(t);
    await t.tap(k('recipe-save'));
    await settle(t);
    expect(cloud.recipes[made['id']]!['items'], [{'text': 'Susam', 'part': 'Üst'}]);
    expect(find.text('0 / 1'), findsOneWidget);
  });

  test('an amount is read and written back without loss', () {
    for (final (typed, number, unit) in const [('0,5', '½', ''), ('1 kaşık', '1', 'kaşık'), ('1,5 kg', '1½', 'kg'), ('1/5 çay kaşığı', '1/5', 'çay kaşığı'),
      ('1 1/3 su bardağı', '1 1/3', 'su bardağı'), ('yarım çay bardağı', '½', 'çay bardağı'), ('3-4 kepçe', '3-4', 'kepçe'), ('6 tane', '6', 'adet'), ('250gr', '250', 'g'),
      ('2,3 kg', '2,3', 'kg'), ('Biraz', '', 'biraz'), ('soyulmuş', '', 'soyulmuş'), ('orta / 3 kaşık', '', 'orta / 3 kaşık'), ('', '', ''), ('12/5', '', '12/5')]) {
      final a = RecipeAmount.of(typed);
      expect((a.number, a.unit), (number, unit), reason: typed);
      final again = RecipeAmount.of(a.text);
      expect((again.number, again.unit), (number, unit), reason: 'again $typed');
    }
  });

  test('kitchen words in every language, whoever typed them', () {
    expect(recipeWord('Zeytinyağı', AppLang.fr), 'Huile d’olive');
    expect(recipeWord('Zeytinyağı', AppLang.tr), 'Zeytinyağı');
    expect(recipeWord('İSOT', AppLang.en), 'Urfa chilli');
    expect(recipeWord('كمون', AppLang.tr), 'كمون', reason: 'not in the list: as typed');
    expect(recipeWord('ملح', AppLang.tr), 'Tuz');
    expect(recipeWord('Cumin', AppLang.ar), 'كمّون');
    expect(recipeWord('Falafel Harcı (A)', AppLang.fr), 'Pâte à falafel (A)');
    expect(recipeWord('1. baharat', AppLang.ar), '1. بهارات');
    expect(recipeWord('Su. Tuz.', AppLang.en), 'Water. Salt.');
    expect(recipeWord('Gizli karışım', AppLang.en), 'Gizli karışım');
  });

  testWidgets('a tap on the amount in the checklist changes only that and keeps the ticks', (t) async {
    final (cloud, _) = await open(t, 'personel', (l) => RecipesPage(link: l));
    await t.tap(k('recipe-$_id'));
    await settle(t);
    await t.tap(k('recipe-item-0'));
    await settle(t);
    await t.tap(k('recipe-item-amount-1'));
    await settle(t);
    await t.tap(k('amount-minus'));
    await t.tap(k('amount-f-¼'));
    await t.tap(k('amount-u-tatlı kaşığı'));
    await t.tap(k('amount-ok'));
    await settle(t);
    expect(cloud.recipes[_id]!['items'], [{'text': 'Yoğurt', 'amount': '1 kase'}, {'text': 'Tuz', 'amount': '1¼ tatlı kaşığı'}, {'text': 'Maydanoz', 'part': 'Üst'}]);
    expect(find.text('1 / 3'), findsOneWidget);
    // Nobody else's change is lost: the newer recipe opens instead.
    cloud.recipes[_id] = {...cloud.recipes[_id]!, 'version': 9, 'name': 'Başkası'};
    await t.tap(k('recipe-item-amount-2'));
    await settle(t);
    await t.tap(k('amount-n-3'));
    await t.tap(k('amount-ok'));
    await settle(t);
    expect(find.text('Başkası'), findsOneWidget);
    expect((cloud.recipes[_id]!['items'] as List)[2], isNot(contains('amount')));
  });

  testWidgets('checklist and amounts in Arabic and French', (t) async {
    addTearDown(() => appLang.value = AppLang.tr);
    for (final l in [AppLang.ar, AppLang.fr]) {
      await open(t, 'personel', (c) => RecipesPage(link: c));
      appLang.value = l;
      await settle(t);
      await t.tap(k('recipe-$_id'));
      await settle(t);
      expect(find.text(l == AppLang.ar ? 'ملح' : 'Sel'), findsOneWidget);
      await shot(t, 'recipes-ticks-${l.name}');
      await t.tap(k('recipe-item-amount-1'));
      await settle(t);
      await shot(t, 'recipes-amount-${l.name}');
      await t.pumpWidget(const SizedBox());
      appLang.value = AppLang.tr;
    }
  });

  testWidgets('someone else changed it: asks before replacing', (t) async {
    final (cloud, _) = await open(t, 'personel', (l) => RecipesPage(link: l));
    await t.tap(k('recipe-$_id'));
    await settle(t);
    await t.tap(k('recipe-edit'));
    await settle(t);
    cloud.recipes[_id] = {...cloud.recipes[_id]!, 'version': 7, 'name': 'Başkası'};
    await t.enterText(k('recipe-name'), 'Benim');
    await t.tap(k('recipe-save'));
    await settle(t);
    expect(cloud.recipes[_id]!['name'], 'Başkası');
    await t.tap(k('recipe-overwrite'));
    await settle(t);
    expect(cloud.recipes[_id]!['name'], 'Benim');
  });

  testWidgets('leaving an edit asks; delete asks too', (t) async {
    final (cloud, _) = await open(t, 'personel', (l) => RecipesPage(link: l));
    await t.tap(k('recipe-$_id'));
    await settle(t);
    await t.tap(k('recipe-edit'));
    await settle(t);
    await t.enterText(k('recipe-note'), 'Başka');
    await t.tap(find.byType(BackButton));
    await settle(t);
    await t.tap(find.text('Vazgeç'));
    await settle(t);
    await t.tap(k('recipe-delete'));
    await settle(t);
    await t.tap(k('recipe-delete-yes'));
    await settle(t);
    expect(cloud.recipes[_id]!['deleted'], true);
    expect(cloud.recipes[_id]!['note'], 'Hepsini karıştır.');
    expect(find.text('Henüz tarif yok.'), findsOneWidget);
  });

  testWidgets('fits a small phone and dark mode', (t) async {
    await open(t, 'personel', (l) => RecipesPage(link: l), size: const Size(320, 640), dark: true);
    await t.tap(k('recipe-$_id'));
    await settle(t);
    await t.tap(k('recipe-item-0'));
    await settle(t);
    await shot(t, 'recipes-small-dark');
    await t.tap(k('recipe-edit'));
    await settle(t);
    await shot(t, 'recipes-edit-small-dark');
    expect(t.takeException(), isNull);
  });

  testWidgets('both apps open it from their menu', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    for (final role in ['personel', 'yonetici']) {
      final cloud = SyntheticCloud();
      final link = cloud.link(role)..pollEvery = Duration.zero;
      await t.runAsync(() => link.login('syn-$role', '47302'));
      await t.pumpWidget(RepaintBoundary(key: shotKey, child: role == 'personel' ? NohutPersonelApp(cloud: link) : NohutOwnerApp(cloud: link)));
      await settle(t, 12);
      await t.tap(find.text('Tarifler').first);
      await settle(t, 12);
      expect(find.text('Deneme Sosu'), findsOneWidget, reason: role);
      await shot(t, 'recipes-desk-$role');
      await t.pumpWidget(const SizedBox());
      await settle(t);
    }
  });
}
