import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/product_customization.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/pos_store.dart';
import 'campaign_menu_test.dart' show fixture, draft;
import 'manager_audit_test.dart' as helpers;

void main() {
 testWidgets('desktop composer orders the first campaign category with its full recipe',(t) async {
  final s=fixture();s['settings']={'qrAutoSync':false,'autoPrint':false};
  s['qrCampaigns']=[(s['qrCampaigns'] as List).first];
  final file=await helpers.mountManager(t,s);
  await helpers.click(t,'Sipariş Al');
  expect(t.widget<ChoiceChip>(find.byType(ChoiceChip).first).label,isA<Text>().having((w)=>w.data,'label','Kampanyalar'));
  await helpers.click(t,'Kampanyalar');
  await helpers.click(t,'Not / Malzeme');expect(find.descendant(of:find.byType(AlertDialog).last,matching:find.byWidgetPredicate((w)=>w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('menu-part-'))),findsNWidgets(5));
  await helpers.click(t,'Kaydet');
  await t.tap(find.byType(DropdownButtonFormField<int>).first);await t.pumpAndSettle();
  await t.tap(find.text('Test Personel B').last);await t.pumpAndSettle();
  await t.tap(find.byType(DropdownButtonFormField<int>).last);await t.pumpAndSettle();
  await t.tap(find.textContaining('Masa 1').last);await t.pumpAndSettle();
  await helpers.click(t,'Siparişi Kaydet');
  final db=PosStore(databaseFile:file);
  final o=asMaps(db.read().data['orders']).single;
  final line=asMaps(asMaps(o['batches']).single['lines']).single;
  expect(orderTotalCents(o),30000);expect(asMaps(line['components']),hasLength(4));
  expect(line['campaignId'],'two');db.dispose();expect(t.takeException(),isNull);
 });
 testWidgets('desktop combo customizes one wrap without changing the other or disposing dialog controllers early',(t) async {
  t.view.physicalSize=const Size(1400,1200);t.view.devicePixelRatio=1;
  addTearDown(t.view.resetPhysicalSize);addTearDown(t.view.resetDevicePixelRatio);
  Json? result;
  await t.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(ctx)=>TextButton(onPressed:() async {result=await customizeLineDialog(ctx,draft(fixture()));},child:const Text('Open'))))));
  await t.tap(find.text('Open'));await t.pumpAndSettle();
  final first=find.byKey(const ValueKey('menu-part-1'));
  await t.tap(find.descendant(of:first,matching:find.widgetWithText(FilterChip,'Domates')));
  await t.enterText(find.byKey(const ValueKey('menu-note-0-1')),'Ek falafel');
  await t.tap(find.byKey(const ValueKey('cut-1-50')));
  await t.pumpAndSettle();
  await t.tap(find.text('Kaydet'));await t.pumpAndSettle();
  final parts=asMaps(result?['components']);
  final half=(cents(parts.first['basePrice'])/2).round();
  expect(cents(result?['price']),30000-half);
  expect(parts.first['removed'],['Domates']);expect(parts.first['note'],'İndirim %50 · Ek falafel');
  expect(parts[1]['removed'],isEmpty);expect(result?['qty'],1);expect(t.takeException(),isNull);
 });
 testWidgets('two menus: each menu and each product has its own options and discount',(t) async {
  t.view.physicalSize=const Size(1400,1000);t.view.devicePixelRatio=1;
  addTearDown(t.view.resetPhysicalSize);addTearDown(t.view.resetDevicePixelRatio);
  List<Json>? result;
  await t.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(ctx)=>TextButton(onPressed:() async {result=await customizeMenuDialog(ctx,draft(fixture())..['qty']=2);},child:const Text('Open'))))));
  await t.tap(find.text('Open'));await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('spice-1-Çok acılı')));
  await t.tap(find.byKey(const ValueKey('unit-1')));await t.pumpAndSettle();
  await t.ensureVisible(find.byKey(const ValueKey('cut-0-20')));await t.tap(find.byKey(const ValueKey('cut-0-20')));
  await t.pumpAndSettle();
  await t.tap(find.text('Kaydet'));await t.pumpAndSettle();
  expect([for(final l in result!) (l['qty'],l['price'],l['note'])],[(1,300,''),(1,240,'İndirim %20')]);
  expect(asMaps(result!.first['components']).first['note'],'Çok acılı');
  expect(asMaps(result!.last['components']).first['note'],'');
 });
}
