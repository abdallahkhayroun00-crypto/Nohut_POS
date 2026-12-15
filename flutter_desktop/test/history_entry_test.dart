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
}
