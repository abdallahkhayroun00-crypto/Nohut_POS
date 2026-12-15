import "package:nohut_falafel_desktop/operations.dart" show sales, ledger;
import "package:nohut_falafel_desktop/overview_metrics.dart" show daySales;
import 'package:flutter_test/flutter_test.dart';
import 'package:nohut_falafel_desktop/history_entry.dart';
import 'package:nohut_falafel_desktop/pos_logic.dart';
import 'package:nohut_falafel_desktop/platform_net.dart';

void main() {
  test('Istanbul midnight, mixed rates, future schedules and legacy baseline', () {
    final db = <String,dynamic>{
      'settings': <String,dynamic>{'platformDeductionRates': <String,dynamic>{'Yemeksepeti': 10}},
      'orders': [
        for (final t in ['20:59','21:00']) {
          'source':'Yemeksepeti','status':'Delivered','createdAt':'2026-12-04T$t:00Z',
          'platformSnapshot': {'orderTotal':100},
        },
      ],
    };
    addFee(db,'Yemeksepeti','2026-12-05',20);
    addFee(db,'Yemeksepeti','2027-01-01',0);
    final report = deliveryNetEstimates(db, (_) => true, source:'Yemeksepeti').single;
    expect(report.deductionCents,3000);
    expect(report.estimatedNetCents,17000);
    expect(monthlyFee(db,'Yemeksepeti','2026-12'),isNull);
    expect(monthlyFee(db,'Yemeksepeti','2027-01'),0);
    expect(() => addFee(db,'Yemeksepeti','2026-12-05',50),throwsFormatException);
    saveManualDailyPlatformSale(db,source:'Yemeksepeti',day:'2026-12-04',
        grossCents:20000,now:DateTime.utc(2026,12,10));
    expect(dashboardDeliveryEstimates(db,'2026-12-04').last.deductionCents,2000);
  });

  test('closed historical sale, correction, stale edit, refund and date guards', () {
    final db = <String,dynamic>{'orders':<dynamic>[], 'nextId': 12};
    void save({Json? old, int qty = 1, String day = '2026-12-04'}) =>
      recordHistory(db, original: old, day: day, time:'00:15', table:1, method:'Nakit',
        lines:[{'qty':qty,'price':30,'name':'Humus'}],reason:'Test',now:DateTime.utc(2026,12,10));
    save();
    final old = asMaps(db['orders']).single;
    expect(old['numberDay'],'2026-12-04');
    expect(old['closed'],true);
    expect(db.keys,unorderedEquals(['orders','nextId']));
    save(old:old,qty:2);
    final updated = asMaps(db['orders']).single;
    expect(orderPaidCents(updated),6000);
    expect(orderDueCents(updated),0);
    expect(updated['dailyNumber'],old['dailyNumber']);
    expect(updated['events'],hasLength(2));
    expect(() => save(old:old),throwsFormatException);
    expect(() => save(day:'2026-12-11'),throwsFormatException);
    db['terminalAttempts'] = [{'orderId':12,'status':'unknown'}];
    expect(() => save(old:updated),throwsFormatException);
    db.remove('terminalAttempts');
    expect(canCorrectSale({...updated,'cancelled':true}),false);
    expect(canCorrectSale({...updated,'payments':[
      ...asMaps(updated['payments']), ...asMaps(updated['payments']),
    ]}),false);
    (updated['payments'] as List).single['refunds'] = [{'amount':1}];
    expect(canCorrectSale(updated),false);
  });

  test('settled pickup moves between Istanbul days without moving receipts', () {
    final db = <String,dynamic>{'orders':<dynamic>[], 'nextId': 12};
    final now = DateTime.utc(2026,12,15);
    for (final day in ['2026-12-10','2026-12-11']) {
      recordHistory(db, day:day,time:'10:00',table:0,method:'Kart',
        lines:[{'qty':1,'price':40,'name':'Test'}],reason:'Test',now:now);
    }
    final original = copyJson(mutableOrder(db,13)!);
    final payment = ledger(db).last.stamp;
    redateSale(db,original,'2026-12-10','00:05','Yanlış gün',now:now);
    final moved = mutableOrder(db,13)!;
    expect(moved['createdAt'],'2026-12-09T21:05:00.000Z');
    expect(moved['deliveredAt'],moved['createdAt']);
    expect(moved['dailyNumber'],2);
    expect(moved['numberDay'],'2026-12-10');
    expect(moved['closed'],true);
    expect(moved['payments'],original['payments']);
    expect(ledger(db).last.stamp,payment);
    expect(sales(db).last.stamp,moved['createdAt']);
    expect(daySales(db,'2026-12-10').orders,2);
    expect(daySales(db,'2026-12-11').orders,0);
    expect((moved['events'] as List).last,contains('Yanlış gün'));
    expect(() => redateSale(db,original,'2026-12-09','13:00','Test',now:now),throwsFormatException);
    redateSale(db,copyJson(moved),'2026-12-10','13:45','Saat',now:now);
    expect(moved['dailyNumber'],2);
    expect(moved['created'],'13:45');
    expect(db.keys,unorderedEquals(['orders','nextId']));
  });

  test('invalid, future, terminal and cancelled date edits leave record intact', () {
    final db = <String,dynamic>{'orders':<dynamic>[], 'nextId':1};
    final now = DateTime.utc(2026,12,15);
    recordHistory(db,day:'2026-12-11',time:'10:00',table:2,method:'Nakit',
        lines:[{'qty':1,'price':40,'name':'Test'}],reason:'Test',now:now);
    final order = mutableOrder(db,1)!;
    final original = copyJson(order);
    void move(String day,String reason) =>
        redateSale(db,copyJson(order),day,'11:00',reason,now:now);
    expect(() => move('2026-12-15','Test'),throwsFormatException);
    expect(() => move('2026-02-30','Test'),throwsFormatException);
    expect(() => move('2026-12-10','  '),throwsFormatException);
    db['terminalAttempts'] = [{'orderId':1,'status':'unknown'}];
    expect(() => move('2026-12-10','Test'),throwsFormatException);
    expect(order,original);
    expect(canRedateSale({...order,'cancelled':true}),false);
    expect(canRedateSale({...order,'source':'Yemeksepeti'}),false);
    expect(canRedateSale({...order,'closed':false}),false);
  });
}
