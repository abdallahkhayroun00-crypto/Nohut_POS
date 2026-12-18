import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import '../lib/reservation_book.dart';

void main(){
  late ReservationBook book;
  late DateTime time;
  setUp((){
    time=DateTime.utc(2027,1,1,10);
    book=ReservationBook(sqlite3.openInMemory(),[{'id':1,'name':'Test','cents':1500}],{},
      seats:{1:2,2:2,3:5},combinations:{'1+2':4},clock:()=>time);
  });
  tearDown(()=>book.db.close());
  BookingData draft()=>{'slot':'2027-01-02T18:00','people':3,'tables':[1,2],
    'name':'Test Guest','phone':'+900000000000','channel':'Telefon','note':'',
    'items':[{'id':1,'qty':2,'cents':1500}],'token':ReservationBook.secret()};
  test('multi-table allocation rolls back on conflict and allows adjacent intervals',(){
    book.reserve({...draft(),'tables':[2],'people':2});
    expect(()=>book.reserve(draft()),throwsStateError);
    expect(book.busy(book.startOf('2027-01-02T18:30')),[2]);
    expect(book.busy(book.startOf('2027-01-02T19:30')),isEmpty);
    expect(book.list(),hasLength(1));
  });
  test('idempotent submission, confirmation, preparation and authorization',(){
    final input=draft();
    final row=book.reserve(input);
    expect(row['total'],3000);
    expect(row.containsKey('phone'),isFalse);
    expect(book.reserve(input)['id'],row['id']);
    expect(()=>book.transition(row['id'],'confirmed',actor:'guest',token:'bad'),throwsStateError);
    expect(()=>book.transition(row['id'],'preparing',actor:'cook'),throwsStateError);
    for(var i=0;i<2;i++){
      book.transition(row['id'],'confirmed',actor:'guest',token:input['token']);
    }
    book.transition(row['id'],'preparing',actor:'cook');
    expect(book.list().single['prep'],'preparing');
    expect(book.db.select('SELECT * FROM booking_event'),hasLength(3));
  });
  test('expired hold cannot displace a later reservation',(){
    final old=book.reserve(draft());
    time=time.add(const Duration(minutes:31));
    book.reserve(draft());
    expect(()=>book.transition(old['id'],'confirmed',actor:'staff'),throwsStateError);
    expect(book.list().where((r)=>r['state']=='expired'),hasLength(1));
  });
  test('invalid capacity, combination and price are rejected',(){
    expect(()=>book.reserve({...draft(),'people':5}),throwsFormatException);
    expect(()=>book.reserve({...draft(),'tables':[1,3]}),throwsFormatException);
    expect(()=>book.reserve({...draft(),'items':[{'id':1,'qty':1,'cents':1}]}),throwsStateError);
    expect(book.list(),isEmpty);
  });
}
