import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

typedef BookingData = Map<String, dynamic>;

/// Single Windows writer. The pilot uses an isolated SQLite database only.
class ReservationBook {
  final Database db;
  final List<BookingData> menu;
  final BookingData layout;
  final DateTime Function() clock;
  final Map<int, int> seats;
  final Map<String, int> combinations;
  final int holdMinutes;
  ReservationBook(this.db, this.menu, this.layout, {
    required this.seats, required this.combinations,
    this.holdMinutes = 30, this.clock = DateTime.now,
  }) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS booking(
        id TEXT PRIMARY KEY, requestHash TEXT UNIQUE, digest TEXT,
        start INTEGER, finish INTEGER, deadline INTEGER, state TEXT,
        guests INTEGER, customer TEXT, phone TEXT, note TEXT,
        channel TEXT, items TEXT, total INTEGER, prep TEXT);
      CREATE TABLE IF NOT EXISTS allocation(
        booking TEXT, num INTEGER, PRIMARY KEY(booking,num));
      CREATE INDEX IF NOT EXISTS by_table ON allocation(num);
      CREATE TABLE IF NOT EXISTS booking_event(
        booking TEXT, stamp INTEGER, actor TEXT, action TEXT);
    ''');
  }
  int get now => clock().toUtc().millisecondsSinceEpoch;
  static String hash(String s) => sha256.convert(utf8.encode(s)).toString();
  static String secret() {
    final rng = Random.secure();
    return base64Url.encode(List.generate(32, (_) => rng.nextInt(256)));
  }
  T atomic<T>(T Function() fn) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final result = fn();
      db.execute('COMMIT');
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }
  void log(String id, String actor, String action) =>
      db.execute('INSERT INTO booking_event VALUES(?,?,?,?)',[id,now,actor,action]);
  void expire() {
    for (final row in db.select("SELECT id FROM booking WHERE state='pending' AND deadline<=?",[now])) {
      db.execute("UPDATE booking SET state='expired' WHERE id=?",[row['id']]);
      log(row['id'] as String,'system','expired');
    }
  }
  int startOf(String slot) {
    if (!RegExp(r'^\d{4}-\d\d-\d\dT(?:1[1-9]|20):(?:00|30)$').hasMatch(slot)) {
      throw const FormatException('Geçersiz saat');
    }
    final date = DateTime.parse('$slot:00Z');
    if (!date.toIso8601String().startsWith(slot)) throw const FormatException('Geçersiz tarih');
    final ms = date.subtract(const Duration(hours: 3)).millisecondsSinceEpoch;
    if (ms <= now || ms > now + 90*86400000) throw const FormatException('Tarih aralık dışında');
    return ms;
  }
  static const duration = 90*60000;
  List<int> busy(int start) => db.select("""
    SELECT DISTINCT a.num FROM allocation a JOIN booking b ON b.id=a.booking
    WHERE b.start < ? AND b.finish > ?
    AND (b.state IN ('confirmed','arrived') OR (b.state='pending' AND b.deadline>?))
  """,[start+duration,start,now]).map((r)=>r['num'] as int).toList();
  BookingData availability(String slot) => {
    'busy':busy(startOf(slot)), 'layout':layout,
    'seats':{for(final e in seats.entries) e.key.toString():e.value},
    'pairs':combinations,'menu':menu,
  };
  BookingData reserve(BookingData input) => atomic(() {
    expire();
    final token = input['token'] as String;
    if (!RegExp(r'^[A-Za-z0-9_-]{43}=?$').hasMatch(token)) throw const FormatException('Anahtar');
    final key = hash(token), digest = hash(jsonEncode(input));
    final prior = db.select('SELECT * FROM booking WHERE requestHash=?',[key]);
    if (prior.isNotEmpty) {
      if (prior.first['digest']!=digest) throw StateError('Talep değişti');
      return publicView(token);
    }
    final start = startOf(input['slot'] as String);
    final tables = List<int>.from(input['tables'] as List)..sort();
    final people = input['people'] as int;
    final cap = tables.length==1 ? seats[tables.single] : combinations[tables.join('+')];
    if (cap==null || people<1 || people>cap || tables.toSet().length!=tables.length ||
        tables.any((n)=>!seats.containsKey(n))) throw const FormatException('Masa kapasitesi uygun değil');
    if (busy(start).any(tables.contains)) throw StateError('Masa artık müsait değil');
    final name = (input['name'] as String).trim(), phone = input['phone'] as String;
    final note = input['note'] as String, channel = input['channel'] as String;
    if (name.length>100 || name.split(RegExp(r'\s+')).length<2 ||
        !RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(phone) || note.length>300 ||
        !['WhatsApp','SMS','WhatsApp + SMS','Telefon'].contains(channel)) {
      throw const FormatException('İletişim bilgilerini kontrol edin');
    }
    final items = <BookingData>[];
    var total = 0;
    for (final line in input['items'] as List) {
      final item = menu.where((p)=>p['id']==line['id']).firstOrNull;
      final qty = line['qty'] as int;
      if (item==null || item['cents']!=line['cents'] || qty<1 || qty>30 ||
          items.any((p)=>p['id']==line['id'])) throw StateError('Menü değişti');
      items.add({...item,'qty':qty});
      total += (item['cents'] as int)*qty;
    }
    final id = 'NH-${secret().substring(0,10)}';
    db.execute('INSERT INTO booking VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',[
      id,key,digest,start,start+duration,min(start,now+holdMinutes*60000),
      'pending',people,name,phone,note,channel,jsonEncode(items),total,items.isEmpty?'none':'waiting']);
    for(final n in tables) {
      db.execute('INSERT INTO allocation VALUES(?,?)',[id,n]);
    }
    log(id,'guest','pending');
    return publicView(token);
  });
  List<int> assigned(String id) => db.select('SELECT num FROM allocation WHERE booking=? ORDER BY num',[id])
      .map((r)=>r['num'] as int).toList();
  BookingData publicView(String token) {
    final row = db.select('SELECT id,state,start,guests,deadline,items,total FROM booking WHERE requestHash=?',[hash(token)]).single;
    return {...row,'tables':assigned(row['id'] as String),
      if(row['state']=='pending' && row['deadline']<=now) 'state':'expired'};
  }
  List<BookingData> list() => atomic(() {
    expire();
    return [for(final row in db.select('SELECT id,start,guests,customer,phone,note,channel,state,items,total,prep FROM booking ORDER BY start'))
      {...row,'tables':assigned(row['id'] as String)}];
  });
  void transition(String id,String action,{required String actor,String? token}) => atomic(() {
    expire();
    final row = db.select('SELECT * FROM booking WHERE id=?',[id]).single;
    if (token!=null && (hash(token)!=row['requestHash'] || !['confirmed','cancelled'].contains(action))) {
      throw StateError('Yetkisiz işlem');
    }
    if (row['state']==action) return;
    const allowed = {
      'pending':['confirmed','cancelled'],
      'confirmed':['arrived','cancelled','absent'],
      'arrived':['completed'],
    };
    if (action=='preparing'||action=='ready') {
      if (!['confirmed','arrived'].contains(row['state']) ||
          row['prep']!=(action=='ready'?'preparing':'waiting')) throw StateError('Hazırlık durumu değişti');
      db.execute('UPDATE booking SET prep=? WHERE id=?',[action,id]);
    } else {
      if (!(allowed[row['state']]?.contains(action)??false) ||
          (action=='absent' && now<row['start']) ||
          (action=='cancelled' && ['preparing','ready'].contains(row['prep']))) {
        throw StateError('İşlem yapılamadı');
      }
      db.execute('UPDATE booking SET state=? WHERE id=?',[action,id]);
    }
    log(id,actor,action);
  });
}
