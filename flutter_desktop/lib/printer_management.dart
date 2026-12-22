import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'ledger_ui.dart';
import 'operations_ui.dart';
import 'pos_logic.dart';
import 'receipt_printer.dart';

class InstalledPrinter {
  const InstalledPrinter(this.name,this.driver,this.port,this.isDefault,this.offline,this.status);
  final String name,driver,port,status;
  final bool isDefault,offline;
}

List<InstalledPrinter> parseWindowsPrinters(String value) {
  if(value.trim().isEmpty)return [];
  final decoded=jsonDecode(value);
  final rows=decoded is List?decoded:[decoded];
  final printers=<InstalledPrinter>[],seen=<String>{};
  for(final row in rows){
    if(row is! Map)continue;
    final name=(row['Name']??'').toString().trim();
    if(name.isEmpty||!seen.add(name.toLowerCase()))continue;
    printers.add(InstalledPrinter(name,(row['DriverName']??'').toString(),
      (row['PortName']??'').toString(),row['Default']==true,
      row['WorkOffline']==true,(row['PrinterStatus']??'').toString()));
  }
  printers.sort((a,b)=>a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return printers;
}

Future<List<InstalledPrinter>> enumerateWindowsPrinters() async {
  if(!Platform.isWindows)throw const FormatException('Yazıcı keşfi Windows üzerinde çalışır.');
  const command=r'$ErrorActionPreference="Stop"; Get-CimInstance Win32_Printer | Select-Object Name,DriverName,PortName,Default,WorkOffline,PrinterStatus | ConvertTo-Json -Compress -Depth 2';
  final encoded=base64Encode([for(final unit in command.codeUnits)...[unit&255,unit>>8]]);
  final process=await Process.run('powershell.exe',
    ['-NoProfile','-NonInteractive','-EncodedCommand',encoded])
    .timeout(const Duration(seconds:15),
      onTimeout:()=>throw const FormatException('Windows yazıcı listesi yanıt vermedi.'));
  if(process.exitCode!=0)throw const FormatException(
    'Windows yazıcıları okunamadı. Print Spooler hizmetini kontrol edin.');
  return parseWindowsPrinters((process.stdout??'').toString());
}

class PrinterManagementPanel extends StatefulWidget {
  const PrinterManagementPanel({super.key,required this.state,required this.edit});
  final Json state;
  final EditState edit;
  @override State<PrinterManagementPanel> createState()=>_PrinterManagementPanelState();
}
class _PrinterManagementPanelState extends State<PrinterManagementPanel>{
  List<InstalledPrinter> printers=[];
  bool busy=false;
  String message='Windows yazıcıları henüz taranmadı.';
  @override void initState(){super.initState();_refresh();}
  Future<void> _refresh()async{
    if(busy)return;
    setState(()=>busy=true);
    try{
      final result=await enumerateWindowsPrinters();
      if(mounted)setState((){
        printers=result;
        message=result.isEmpty?'Yüklü yazıcı bulunamadı. Windows üzerinden sürücüyü yükleyin.':
          result.length.toString()+' yüklü yazıcı bulundu.';
      });
    }on FormatException catch(e){
      if(mounted)setState(()=>message=e.message);
    }catch(_){
      if(mounted)setState(()=>message='Yazıcı durumu okunamadı.');
    }finally{if(mounted)setState(()=>busy=false);}
  }
  void _select(String field,String name)=>widget.edit((state){
    final cfg=state.putIfAbsent('settings',()=> <String,dynamic>{}) as Map;
    cfg[field]=name;
  });
  Future<void> _test(String printer)async{
    if(printer.trim().isEmpty){setState(()=>message='Önce yazıcı seçin.');return;}
    if(printer.toLowerCase().contains('pdf')||printer.toLowerCase().contains('xps')){
      setState(()=>message='PDF/XPS fiziksel fiş yazıcısı değildir.');return;
    }
    final confirmed=await confirmAction(context,'Test Fişi',
      'Seçilen yazıcıya test gönderilsin mi?\n'+printer,
      confirm:'Testi Yazdır');
    if(!confirmed||!mounted)return;
    setState(()=>busy=true);
    try{
      await windowsPrint('NOHUT FALAFEL · TEST FİŞİ\n'
        'Türkçe: ğ ı İ ş ç ö ü\nSOL |--------------------| SAĞ\n'
        'Kağıt: ${(widget.state['settings'] as Map?)?['paperWidthMm'] ?? 57} mm\n'
        'Bu bir sipariş değildir.',
        printer,settings:widget.state['settings'] as Map?);
      if(mounted)setState(()=>message='Test kuyruğa gönderildi; gerçek çıktıyı kontrol edin.');
    }on FormatException catch(e){
      if(mounted)setState(()=>message=e.message);
    }catch(_){
      if(mounted)setState(()=>message='Test başarısız. Sürücü ve portu kontrol edin.');
    }finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context){
    final cfg=widget.state['settings'] as Map? ?? {};
    final mainPrinter=(cfg['printerName']??'').toString();
    List<DropdownMenuItem<String>> entries(String chosen)=>[
      if(chosen.isNotEmpty&&!printers.any((p)=>p.name==chosen))
        DropdownMenuItem(value:chosen,child:Text(chosen+' · bulunamadı')),
      for(final p in printers)
        DropdownMenuItem(value:p.name,
          child:Text(p.name+(p.isDefault?' · Windows varsayılanı':'')+
            (p.offline?' · Çevrimdışı':''),overflow:TextOverflow.ellipsis)),
    ];
    final chosen=printers.where((p)=>p.name==mainPrinter).firstOrNull;
    final missing=printers.isNotEmpty&&mainPrinter.isNotEmpty&&chosen==null;
    return LedgerSheet(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      LedgerHead(title:'Fiş yazıcısı',size:19,
        subtitle:'Masa, Gel-Al ve Trendyol Go fişleri bu yazıcıdan çıkar.',
        trailing:FilledButton.icon(key:const ValueKey('printer-test'),
          onPressed:busy?null:()=>_test(mainPrinter),
          icon:const Icon(Icons.receipt_outlined,size:18),label:const Text('Test Fişi'))),
      const SizedBox(height:14),
      if(busy)const Padding(padding:EdgeInsets.only(bottom:10),child:LinearProgressIndicator()),
      DropdownButtonFormField<String>(
        key:ValueKey('printer-main-'+mainPrinter+'-'+printers.length.toString()),
        initialValue:mainPrinter.isEmpty?null:mainPrinter,
        isExpanded:true,hint:const Text('Yazıcı seçin'),
        decoration:const InputDecoration(labelText:'Yazıcı'),
        items:entries(mainPrinter),
        onChanged:busy?null:(v){if(v!=null)_select('printerName',v);},
      ),
      const SizedBox(height:10),
      Text(missing?'Seçili yazıcı bu bilgisayarda bulunamadı. Kabloyu kontrol edin veya başka yazıcı seçin.'
          :chosen==null?message
          :(chosen.offline?'Çevrimdışı':'Windows listesinde')+' · Sürücü: '+chosen.driver+' · Port: '+chosen.port,
        style:Ledger.small.copyWith(color:missing||chosen?.offline==true?Ledger.debit:null)),
      if(chosen!=null&&message.startsWith('Test'))Padding(padding:const EdgeInsets.only(top:4),
        child:Text(message,style:Ledger.small)),
      const SizedBox(height:8),
      Wrap(spacing:8,runSpacing:8,children:[
        TextButton.icon(onPressed:busy?null:_refresh,
          icon:const Icon(Icons.refresh,size:18),label:const Text('Yazıcıları Yenile')),
        TextButton.icon(
          onPressed:busy?null:()async{
            if(Platform.isWindows){
              await Process.start('explorer.exe',['ms-settings:printers']);
            }else{
              setState(()=>message='Windows ayarları yalnızca Windows’ta açılır.');
            }
          },
          icon:const Icon(Icons.open_in_new,size:18),
          label:const Text('Windows Yazıcı Ayarları')),
      ]),
    ]));
  }
}
