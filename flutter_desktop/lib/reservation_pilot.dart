import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'reservation_book.dart';

/// Synthetic test build only. No LAN, production data, messages or sale writes.
class ReservationPilot extends StatefulWidget {
  final Map<int,Rect> positions;
  const ReservationPilot(this.positions,{super.key});
  @override
  State<ReservationPilot> createState()=>_ReservationPilotState();
}
class _ReservationPilotState extends State<ReservationPilot> {
  HttpServer? server;
  ReservationBook? book;
  String? error;
  Timer? timer;
  String search = '';
  DateTime? selectedDay;
  String dayKey(int stamp) => DateTime.fromMillisecondsSinceEpoch(stamp,isUtc:true)
      .add(const Duration(hours:3)).toString().substring(0,10);
  Future<void> selectDay() async {
    final today = DateTime.now();
    final choice = await showDatePicker(context:context,
      initialDate:selectedDay??today,firstDate:today.subtract(const Duration(days:90)),
      lastDate:today.add(const Duration(days:91)));
    if(mounted && choice!=null) setState(()=>selectedDay=choice);
  }
  String get origin=>'http://127.0.0.1:${server!.port}';
  @override
  void initState(){
    super.initState();
    unawaited(start());
  }
  Future<void> start() async {
    try {
      final menu=jsonDecode(await rootBundle.loadString('assets/menu.json'));
      final html=await rootBundle.loadString('assets/reservasyon/index.html');
      final logo=await rootBundle.load('assets/brand/nohut-logo.webp');
      final socket=await HttpServer.bind(InternetAddress.loopbackIPv4,0);
      if(!mounted){await socket.close(force:true);return;}
      server=socket;
      final b=ReservationBook(sqlite3.openInMemory(),[
        for(final p in menu['products']) if(p['active']==true && p['price'] is num)
          {'id':p['id'],'name':p['name'],'cents':(p['price']*100).round()}
      ],{for(final p in widget.positions.entries)
        '${p.key}':[p.value.left,p.value.top,p.value.width,p.value.height]},
        seats:const {1:2,2:2,3:5,4:5,5:2},combinations:const {'1+2':4,'3+4':8});
      book=b;
      socket.listen((req) async {
        final res=req.response;
        res.headers.set('Cache-Control','no-store');
        res.headers.set('Referrer-Policy','no-referrer');
        res.headers.set('Content-Security-Policy',"default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'");
        try {
          if(!mounted || req.headers.value('host')!='127.0.0.1:${socket.port}') throw const FormatException();
          if(req.method=='GET' && req.uri.path=='/reservasyon/'){
            res.headers.contentType=ContentType.html;
            res.write(html);
          }else if(req.method=='GET' && req.uri.path=='/reservasyon/logo.webp'){
            res.headers.contentType=ContentType('image','webp');
            res.add(logo.buffer.asUint8List(logo.offsetInBytes,logo.lengthInBytes));
          }else{
            if(req.method!='POST'||req.uri.path!='/reservasyon/api'||req.headers.value('origin')!=origin||
                req.headers.contentType?.mimeType!='application/json'||req.contentLength<1||req.contentLength>16384){
              throw const FormatException();
            }
            final input=jsonDecode(await utf8.decoder.bind(req).join()) as BookingData;
            if(!mounted) return;
            final action=input['action'];
            BookingData result;
            if(action=='availability'){
              result=b.availability(input['slot'] as String);
            }else if(action=='reserve'){
              result=b.reserve(input);
            }else{
              final token=input['token'] as String;
              final current=b.publicView(token);
              if(action!='status') b.transition(current['id'] as String,action as String,actor:'guest',token:token);
              result=b.publicView(token);
            }
            res.headers.contentType=ContentType.json;
            res.write(jsonEncode(result));
            if(action!='availability' && action!='status') setState((){});
          }
        }catch(e){
          res.statusCode=e is StateError?409:400;
          res.write(e is StateError?'Durum değişti. Tekrar kontrol edin.':'Bilgileri ve saati kontrol edin.');
        }finally{await res.close();}
      });
      timer=Timer.periodic(const Duration(seconds:20),(_)=>setState((){}));
      setState((){});
    }catch(_){if(mounted) setState(()=>error='Test başlatılamadı');}
  }
  @override
  void dispose(){
    timer?.cancel();
    server?.close(force:true);
    book?.db.close();
    super.dispose();
  }
  Future<void> change(String id,String action) async {
    if(action=='confirmed'){
      final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Müşteri telefonda onay verdi mi?'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Vazgeç')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Evet, onayladı'))]));
      if(yes!=true||!mounted)return;
    }
    try{book!.transition(id,action,actor:action=='confirmed'?'test-cashier:phone':'test-cashier');error=null;}
    catch(_){error='Durum değişti veya işlem uygun değil.';}
    setState((){});
  }
  @override
  Widget build(BuildContext context){
    final all=book?.list()??<BookingData>[];
    final rows=all.where((r)=>
      (selectedDay==null || dayKey(r['start'] as int)==selectedDay.toString().substring(0,10)) &&
      [r['customer'],r['phone'],r['id']].any((value)=>value.toString().toLowerCase().contains(search))
    ).toList();
    final active=rows.where((r)=>['pending','confirmed','arrived'].contains(r['state']));
    final guests=active.fold<int>(0,(sum,r)=>sum+(r['guests'] as int));
    final pending=rows.where((r)=>r['state']=='pending').length;
    final estimate=rows.where((r)=>['confirmed','arrived'].contains(r['state']))
        .fold<int>(0,(sum,r)=>sum+(r['total'] as int));
    final counts=<String,int>{};
    for(final r in rows.where((r)=>['confirmed','arrived'].contains(r['state']))){
      for(final p in jsonDecode(r['items'] as String)){
        final key="${DateTime.fromMillisecondsSinceEpoch(r['start'] as int,isUtc:true).add(const Duration(hours:3)).toString().substring(0,16)} · ${p['name']}";
        counts[key]=(counts[key]??0)+(p['qty'] as int);
      }
    }
    const labels={'pending':'Onay bekliyor','confirmed':'Onaylandı','cancelled':'İptal edildi','expired':'Süresi doldu','arrived':'Misafir geldi','absent':'Gelmedi','completed':'Tamamlandı'};
    return Dialog.fullscreen(child:Scaffold(appBar:AppBar(title:const Text('Rezervasyonlar · TEST')),
      body:ListView(padding:const EdgeInsets.all(24),children:[
        const Text('Sadece örnek bilgiler kullanın. Pencere kapanınca test kayıtları silinir. Mesaj ve satış işlemleri kapalı.'),
        if(book!=null) SelectableText('$origin/reservasyon/'),
        if(error!=null) Text(error!),
        TextField(decoration:const InputDecoration(labelText:'Ad, telefon veya rezervasyon numarası'),
          onChanged:(v)=>setState(()=>search=v.trim().toLowerCase())),
        Wrap(spacing:12,crossAxisAlignment:WrapCrossAlignment.center,children:[
          OutlinedButton.icon(onPressed:selectDay,icon:const Icon(Icons.calendar_month),
            label:Text(selectedDay==null?'Tarih seç':selectedDay.toString().substring(0,10))),
          if(selectedDay!=null) TextButton(onPressed:()=>setState(()=>selectedDay=null),child:const Text('Tüm günler')),
          Text('Aktif: ${active.length} · Misafir: $guests · Onay bekleyen: $pending'),
          Text('Tahmini ön sipariş: ${(estimate/100).toStringAsFixed(2)} TL'),
        ]),
        const Divider(),
        Text('Mutfak · Onaylanan ürünler',style:Theme.of(context).textTheme.titleLarge),
        for(final e in counts.entries) Text('${e.key} × ${e.value}'),
        const Divider(),
        if(rows.isEmpty) const Text('Henüz rezervasyon yok. Test bağlantısını bu bilgisayarda açın.'),
        for(final r in rows) Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(
          crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text("${r['customer']} · ${r['guests']} kişi · Masa ${(r['tables'] as List).join(' + ')} · ${labels[r['state']]}"),
          Text("${DateTime.fromMillisecondsSinceEpoch(r['start'] as int,isUtc:true).add(const Duration(hours:3)).toString().substring(0,16)} · ${r['id']} · ${r['phone']} · ${r['channel']}"),
          Text("${r['note']}"),
          for(final p in jsonDecode(r['items'] as String)) Text("${p['name']} × ${p['qty']}"),
          ExpansionTile(title:const Text('İşlem geçmişi'),children:[
            for(final event in book!.db.select('SELECT * FROM booking_event WHERE booking=? ORDER BY rowid',[r['id']]))
              ListTile(title:Text("${event['actor']} · ${event['action']}"),
                subtitle:Text(DateTime.fromMillisecondsSinceEpoch(event['stamp'] as int).toString())),
          ]),
          Wrap(spacing:8,children:[
            for(final e in <String,String>{
              if(r['state']=='pending')'confirmed':'Telefon ile Onayla',
              if(['pending','confirmed'].contains(r['state']))'cancelled':'İptal Et',
              if(r['state']=='confirmed') ...{'arrived':'Misafir Geldi','absent':'Gelmedi'},
              if(['confirmed','arrived'].contains(r['state'])) ...{
                if(r['prep']=='waiting') 'preparing':'Hazırlamaya Başla',
                if(r['prep']=='preparing') 'ready':'Hazır',
              },
              if(r['state']=='arrived')'completed':'Testi Tamamla',
            }.entries) OutlinedButton(onPressed:()=>change(r['id'] as String,e.key),child:Text(e.value)),
          ])
        ])))
      ])));
  }
}
