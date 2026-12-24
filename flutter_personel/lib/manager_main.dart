import 'app_lang.dart';
import 'tr.dart';
import 'waiting_orders.dart' show refusedOrders;
import 'account_page.dart';
import 'app_prefs.dart';
import 'cloud_team_week.dart';
import 'requests_page.dart' show RequestsPage;
import 'cloud_notifications.dart';
import 'cloud_overview.dart';
import 'dart:async';
import 'live_orders.dart';
import 'live_sync.dart';
import 'recipes_page.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:nohut_core/management_sections.dart';
import 'package:nohut_core/report_period.dart';

import 'menu_qr_page.dart';
import 'models.dart' show menuCategoryLabel;
import 'heard_reviews.dart';
import 'kitchen_card.dart';
import 'money_page.dart';
import 'orders_ledger_page.dart';
import 'platform_page.dart';
import 'profile_pages.dart';
import 'expense_drafts.dart';
import 'event_alert.dart';
import 'home.dart';
import 'manager_finance.dart';
import 'owner_api.dart';
import 'menu_admin_page.dart';
import 'owner_payroll.dart';
import 'team_performance_page.dart';
import 'team_week.dart';
import 'demand_page.dart';
import 'desk.dart';
import 'sales_page.dart';
import 'browser_storage.dart';
import 'cloud_link.dart' show CloudLink;
import 'pos_api.dart';
import 'trendyol_live.dart' show reviewPlatformName;
import 'style.dart';
import 'tables_board.dart';
import 'online_board.dart';
import 'order_sheet.dart';
import 'app_update.dart';
import 'phone_alerts.dart';
import 'open_accounts.dart';
import 'web_sign_in.dart' show WebLogin;
import 'work_page.dart' show WorkFormat;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  useBrowserStorageIfNeeded();
  runApp(const NohutOwnerApp());
}

class NohutOwnerApp extends StatefulWidget {
  const NohutOwnerApp({super.key, this.signIn, this.cloud, this.onSignOut});
  /// Restaurant browser build: shared three-step sign-in (web_main.dart).
  final Widget Function(WebLogin login)? signIn;
  /// Cloud-only Nohut app (app_main.dart): already signed in; no kasa pairing.
  final CloudLink? cloud;
  final VoidCallback? onSignOut;
  @override
  State<NohutOwnerApp> createState() => _NohutOwnerAppState();
}

class _NohutOwnerAppState extends State<NohutOwnerApp> with WidgetsBindingObserver {
  final api = OwnerApi();
  late final controller = PersonelController(api,StaffNotifications());
  bool ready=false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }
  Future<void> _start() async {
    try {
      await api.enableCloud('yonetici', link: widget.cloud);
      await controller.start();
    }
    catch (_) { /* Pairing screen remains available. */ }
    finally { if(mounted) setState(()=>ready=true); }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state==AppLifecycleState.resumed && api.paired) unawaited(controller.refresh());
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    controller.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context)=>NohutMaterialApp(languageServer:widget.cloud?.appLanguage,
    title:'Nohut Yönetim',
    home: !ready ? const Scaffold(body:Center(child:CircularProgressIndicator())) :
      api.paired ? OwnerHome(controller:controller,api:api,onUnpair:(){
        if(widget.onSignOut!=null){widget.onSignOut!();return;}
        setState((){});
      }) :
      widget.onSignOut!=null ? _SignedOut(onSignOut:widget.onSignOut!) :
      widget.signIn!=null ? widget.signIn!((user,pin) async {
        await api.webLogin(user,pin);
        if(mounted) setState((){});
        await controller.refresh();
      }) :
      _OwnerPair(api:api,onPaired:() async {
        if(mounted) setState((){});
        await controller.refresh();
      }),
  );
}

/// Cloud app: the session ended (PIN locked, revoked); back to sign-in.
class _SignedOut extends StatelessWidget {
  const _SignedOut({required this.onSignOut});
  final VoidCallback onSignOut;
  @override
  Widget build(BuildContext context){
    WidgetsBinding.instance.addPostFrameCallback((_)=>onSignOut());
    return const Scaffold(body:Center(child:CircularProgressIndicator()));
  }
}

class _OwnerPair extends StatefulWidget {
  const _OwnerPair({required this.api,required this.onPaired});
  final OwnerApi api;
  final Future<void> Function() onPaired;
  @override
  State<_OwnerPair> createState()=>_OwnerPairState();
}
class _OwnerPairState extends State<_OwnerPair> {
  final code=TextEditingController(),user=TextEditingController(),pin=TextEditingController();
  final password=TextEditingController(),totp=TextEditingController();
  bool busy=false,scanning=false,newCloudDevice=false,skipUnlock=false;
  String? error;
  @override
  void dispose(){code.dispose();user.dispose();pin.dispose();password.dispose();totp.dispose();super.dispose();}
  bool get trustedUnlock => !newCloudDevice && !skipUnlock && widget.api.cloud?.needsUnlock == true;
  Future<void> signIn() async {
    if(busy)return;
    if((!trustedUnlock && user.text.trim().length<3) || !RegExp(r'^[0-9]{5}$').hasMatch(pin.text) ||
        (newCloudDevice && (password.text.isEmpty || !RegExp(r'^[0-9]{6}$').hasMatch(totp.text)))){
      setState(()=>error='Giriş bilgilerini ve 5 haneli PIN’i eksiksiz girin.');
      return;
    }
    setState((){busy=true;error=null;});
    try {
      if(trustedUnlock){
        await widget.api.unlockOwnerDevice(pin.text);
      }else if(newCloudDevice){
        await widget.api.loginOwnerDevice(user.text,password.text,totp.text,pin.text);
      }else{
        await widget.api.login(user.text,pin.text);
      }
      if(mounted) await widget.onPaired();
    } on FormatException catch (e) {
      if(mounted)setState(()=>error=e.message);
    } catch (_) {
      if(mounted)setState(()=>error='Bulut bağlantısı kurulamadı.');
    } finally {
      if(mounted){password.clear();totp.clear();pin.clear();setState(()=>busy=false);}
    }
  }
  Future<void> webSignIn() async {
    if(busy)return;
    if(user.text.trim().length<3 || !RegExp(r'^[0-9]{5}$').hasMatch(pin.text)){
      setState(()=>error='Kullanıcı adı ve 5 haneli PIN girin.');
      return;
    }
    setState((){busy=true;error=null;});
    try {
      await widget.api.webLogin(user.text,pin.text);
      if(mounted) await widget.onPaired();
    } on FormatException catch (e) {
      if(mounted)setState(()=>error=e.message);
    } catch (_) {
      if(mounted)setState(()=>error='Restoran bilgisayarına ulaşılamadı.');
    } finally {
      if(mounted){pin.clear();setState(()=>busy=false);}
    }
  }
  Future<void> pair(String raw) async {
    if(busy)return;
    setState((){busy=true;scanning=false;error=null;});
    try {
      await widget.api.enroll(raw);
      if(mounted) await widget.onPaired();
    } catch (_) {
      if(mounted)setState(()=>error='Yönetim eşleştirmesi doğrulanamadı. Windows ve Wi-Fi bağlantısını kontrol edin.');
    } finally {
      if(mounted)setState(()=>busy=false);
    }
  }
  @override
  Widget build(BuildContext context) {
    final nc=context.nohut;
    final scheme=Theme.of(context).colorScheme;
    return Scaffold(
      appBar:AppBar(title:const Text('Nohut Yönetim')),
      body:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:530),
        child:ListView(padding:const EdgeInsets.fromLTRB(16,16,16,24),children:[
          const NohutBrandHeader(subtitle:'İşletme sahibi paneli'),
          const SizedBox(height:18),
          if(kIsWeb) Card(child:Padding(padding:const EdgeInsets.fromLTRB(16,16,16,16),child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Text('Restoran Wi-Fi girişi',style:TextStyle(fontWeight:FontWeight.w800,fontSize:16)),
            const SizedBox(height:4),
            Text('İşletme sahibi kullanıcı adı ve 5 haneli PIN.',style:TextStyle(color:nc.muted,fontSize:13)),
            const SizedBox(height:12),
            TextField(key:const ValueKey('owner-web-user'),controller:user,autocorrect:false,
              textInputAction:TextInputAction.next,
              decoration:const InputDecoration(labelText:'Kullanıcı adı',prefixIcon:Icon(Icons.person_outline))),
            const SizedBox(height:10),
            TextField(key:const ValueKey('owner-web-pin'),controller:pin,obscureText:true,maxLength:5,
              keyboardType:TextInputType.number,onSubmitted:(_)=>webSignIn(),
              decoration:const InputDecoration(labelText:'PIN (5 hane)',prefixIcon:Icon(Icons.lock_outline),counterText:'')),
            FilledButton.icon(key:const ValueKey('owner-web-submit'),onPressed:busy?null:webSignIn,
              icon:const Icon(Icons.login),label:const Text('Giriş Yap')),
            if(busy) const Padding(padding:EdgeInsets.only(top:8),child:LinearProgressIndicator()),
            if(error!=null) Padding(padding:const EdgeInsets.only(top:10),child:Text(error!,
              style:TextStyle(color:scheme.error,fontWeight:FontWeight.w600))),
          ]))),
          if(!kIsWeb && widget.api.cloud!=null) Card(child:Padding(padding:const EdgeInsets.fromLTRB(16,16,16,16),child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Text('Her yerden giriş',style:TextStyle(fontWeight:FontWeight.w800,fontSize:16)),
            const SizedBox(height:4),
            Text(trustedUnlock?'Güvenilen cihaz: 5 haneli PIN ile açın.':newCloudDevice?'Yeni cihaz için mevcut sahip şifresi ve bulut doğrulama kodu gerekir. Sonrasında PIN kullanılır.':'Kullanıcı adı ve 5 haneli PIN. Yeni sahip cihazı için aşağıdaki doğrulamayı seçin.',
              style:TextStyle(color:nc.muted,fontSize:13)),
            const SizedBox(height:12),
            if(!trustedUnlock) TextField(key:const ValueKey('owner-cloud-user'),controller:user,autocorrect:false,
              textInputAction:TextInputAction.next,
              decoration:const InputDecoration(labelText:'Kullanıcı adı',prefixIcon:Icon(Icons.person_outline))),
            if(newCloudDevice) ...[
              const SizedBox(height:10),
              TextField(controller:password,obscureText:true,autocorrect:false,enableSuggestions:false,
                decoration:const InputDecoration(labelText:'Sahip bulut şifresi')),
              const SizedBox(height:10),
              TextField(controller:totp,obscureText:true,maxLength:6,keyboardType:TextInputType.number,
                decoration:const InputDecoration(labelText:'Bulut doğrulama kodu (6 hane)')),
            ],
            const SizedBox(height:10),
            TextField(key:const ValueKey('owner-cloud-pin'),controller:pin,obscureText:true,maxLength:5,
              keyboardType:TextInputType.number,onSubmitted:(_)=>signIn(),
              decoration:const InputDecoration(labelText:'PIN (5 hane)',prefixIcon:Icon(Icons.lock_outline),counterText:'')),
            FilledButton.icon(key:const ValueKey('owner-cloud-submit'),onPressed:busy?null:signIn,
              icon:const Icon(Icons.login),label:Text(trustedUnlock?'Aç':newCloudDevice?'Cihazı Yetkilendir':'Giriş Yap')),
            TextButton(onPressed:busy?null:()=>setState((){newCloudDevice=!newCloudDevice;skipUnlock=true;error=null;password.clear();totp.clear();pin.clear();}),
                child:Text(newCloudDevice?'Kullanıcı adı ve PIN ile giriş':'Yeni sahip cihazını doğrula')),
          ]))),
          if(!kIsWeb && widget.api.cloud!=null) const SizedBox(height:12),
          if(!kIsWeb) Card(child:Padding(padding:const EdgeInsets.fromLTRB(16,16,16,16),child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Row(children:[
              Icon(Icons.admin_panel_settings_outlined,color:nc.heading),
              const SizedBox(width:10),
              const Expanded(child:Text('Bu telefonu yönetici cihazı yapın',
                style:TextStyle(fontWeight:FontWeight.w800,fontSize:16))),
            ]),
            Padding(padding:const EdgeInsets.only(top:6,bottom:14),child:Text(
              'Windows POS’ta Personel › Telefon Bağlantısı › Yönetim APK Eşleştir’i açın ve QR kodunu okutun. '
              'Bu kodu yalnızca işletme sahibi oluşturabilir.',
              style:TextStyle(color:nc.muted,fontSize:13,height:1.35))),
            if(scanning) Padding(padding:const EdgeInsets.only(bottom:10),child:SizedBox(height:280,
              child:ClipRRect(borderRadius:BorderRadius.circular(14),child:MobileScanner(onDetect:(capture){
                final raw=capture.barcodes.firstOrNull?.rawValue;
                if(raw!=null && !busy) unawaited(pair(raw));
              })))),
            FilledButton.icon(key:const ValueKey('owner-pair-scan'),
              onPressed:busy?null:()=>setState(()=>scanning=!scanning),
              icon:Icon(scanning?Icons.close:Icons.qr_code_scanner),
              label:Text(scanning?'Kamerayı Kapat':'Yönetim QR Kodunu Tara')),
            Theme(data:Theme.of(context).copyWith(dividerColor:Colors.transparent),child:ExpansionTile(
              tilePadding:EdgeInsets.zero,
              title:Text('Kamera yoksa kodu elle girin',
                style:TextStyle(fontSize:13.5,color:nc.muted,fontWeight:FontWeight.w600)),
              children:[
                TextField(key:const ValueKey('owner-pair-code'),controller:code,obscureText:true,
                  decoration:const InputDecoration(labelText:'Yönetim eşleştirme kodu',prefixIcon:Icon(Icons.key_outlined))),
                const SizedBox(height:10),
                OutlinedButton(key:const ValueKey('owner-pair-submit'),
                  onPressed:busy?null:()=>pair(code.text),child:const Text('Güvenli Bağlan')),
              ])),
            if(busy) const Padding(padding:EdgeInsets.only(top:8),child:LinearProgressIndicator()),
            if(error!=null) Padding(padding:const EdgeInsets.only(top:10),child:Text(error!,
              key:const ValueKey('owner-pair-error'),
              style:TextStyle(color:scheme.error,fontWeight:FontWeight.w600))),
          ]))),
          const SizedBox(height:12),
          Text('Telefon ve Windows POS aynı restoran Wi-Fi ağında olmalıdır. Finans ve maaş verileri '
            'telefonda şifreli saklanır. Telefon kaybolursa Windows’ta yeni Yönetim QR kodu oluşturun; eski telefonun erişimi biter.',
            textAlign:TextAlign.center,style:TextStyle(fontSize:12.5,color:nc.muted,height:1.4)),
        ]))),
    );
  }
}

class OwnerHome extends StatefulWidget {
  const OwnerHome({super.key,required this.controller,required this.api,required this.onUnpair});
  final PersonelController controller;
  final OwnerApi api;
  final VoidCallback onUnpair;
  @override
  State<OwnerHome> createState()=>_OwnerHomeState();
}

class _OwnerHomeState extends State<OwnerHome> {
  static const icons=<IconData>[
    Icons.dashboard_outlined,Icons.table_restaurant_outlined,Icons.delivery_dining_outlined,
    Icons.toggle_on_outlined,Icons.star_outline,Icons.storefront_outlined,Icons.menu_book_outlined,
    Icons.account_balance_wallet_outlined,Icons.point_of_sale_outlined,
    Icons.bar_chart_outlined,Icons.account_balance_wallet_outlined,
    Icons.trending_up_outlined,Icons.settings_outlined,
  ];
  String section='dashboard';
  String day=ReportPeriod.day(ReportPeriod.today());
  Json? data,google,payroll,dataYesterday,dataLastWeek,market,platformReviews;
  bool reviewsBusy=false;
  String? reviewPlatform;
  String? reviewsError;
  int reviewStarFilter=0;
  bool marketBusy=false;
  String? marketError;
  /// Replies queued from this phone that Nohut POS has not published yet.
  final Set<String> pendingReplies={};
  String? payrollError;
  CloudNotificationFeed? noticeFeed;
  bool noticeLoading=false;
  bool loading=false,offline=true,googleBusy=false;
  String? error,googleError;
  Timer? timer;
  OwnerApi get api=>widget.api;
  ExpenseDraftStore get finance=>api.finance!;
  /// Who is signed in: the cloud username, else the paired owner's name.
  String get whoName=>(api.cloud?.shownName??'').isNotEmpty?api.cloud!.shownName:api.sessionUser??api.ownerName??'İşletme sahibi';
  /// Platform Yönetimi: the Windows cards over the owner channel.
  late final PlatformSource platforms=OwnerPlatformSource(api.request);
  @override
  void initState(){
    super.initState();
    DeskMenu.lend(this,widget.controller,(open)=>deskMenu());
    widget.controller.addListener(_checkPopups);
    unawaited(refresh());
    unawaited(loadNotifications());
    timer=Timer.periodic(const Duration(seconds:30),(_){
      if(!loading && widget.controller.online)unawaited(refresh());
      unawaited(loadNotifications());
    });
    final cloud=api.cloudMode?api.cloud:null;
    if(cloud!=null){
      live=LiveSync(read:cloud.watermark,onChange:(_)async{if(mounted){await loadNotifications();if(!loading)await refresh();}})
        ..changes.stream.listen((_){if(mounted)setState((){});})
        ..start();
    }
  }
  LiveSync? live;
  @override
  void dispose(){DeskMenu.takeBack(this);widget.controller.removeListener(_checkPopups);timer?.cancel();live?.dispose();_teamWeeks?.dispose();super.dispose();}
  bool _popupOpen=false;
  /// New booking / online order / review: the same centred card as on Windows.
  void _checkPopups(){
    final c=widget.controller;
    if(!mounted||_popupOpen||c.popups.isEmpty)return;
    final route=ModalRoute.of(context);
    if(route!=null&&!route.isCurrent)return;
    final e=c.popups.removeAt(0);
    _popupOpen=true;
    showDialog<String>(context:context,builder:(_)=>EventPopup(event:e,more:c.popups.length)).then((action){
      _popupOpen=false;
      if(!mounted)return;
      if(action=='open'){
        final cat='${e['category']}';
        if(cat=='order.platform')go('online');
        else if(cat.startsWith('order')||cat=='reservation')go('tables');
        else if(cat=='review')go('reviews');
      }
      Future<void>.delayed(const Duration(milliseconds:300),_checkPopups);
    });
  }
  int _overviewGeneration=0;
  bool _overviewCurrent(int generation, String selected) =>
      mounted && generation==_overviewGeneration && day==selected;
  Future<void> refresh({bool replace=false}) async {
    if(!mounted || (loading && !replace))return;
    final generation=++_overviewGeneration;
    final selected=day;
    setState((){loading=true;error=null;});
    try {
      final cached=await api.cachedOverview(selected);
      if(!_overviewCurrent(generation,selected))return;
      setState((){data=cached??data;offline=true;});
      final fresh=await api.overview(selected);
      if(!_overviewCurrent(generation,selected))return;
      setState((){data=fresh;offline=false;});
      unawaited(loadPayroll());
      unawaited(loadComparisons(selected,generation));
    } catch(_){
      if(_overviewCurrent(generation,selected))setState((){offline=true;error='Sunucuya ulaşılamadı. İnternet bağlantınızı kontrol edin; varsa son kopya gösterilir.';});
    } finally {if(_overviewCurrent(generation,selected))setState(()=>loading=false);}
  }
  /// Dün and geçen hafta aynı gün for the POS-style deltas on Genel Bakış.
  Future<void> loadComparisons(String selected,int generation) async {
    String shift(int days)=>ReportPeriod.day(ReportPeriod.parse(selected).subtract(Duration(days:days)));
    try {
      final r=await Future.wait([api.overview(shift(1)),api.overview(shift(7))]);
      if(_overviewCurrent(generation,selected))setState((){dataYesterday=r[0];dataLastWeek=r[1];});
    } catch(_){/* deltas show "—" */}
  }
  /// Owner 2026-12-19: an easy Çıkış Yap (drawer, account menu, Ayarlar).
  Future<void> confirmLogout() async {
    final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Çıkış yapılsın mı?'),
      content:const Text('Tekrar girmek için kullanıcı adı ve PIN gerekir.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Vazgeç')),
        FilledButton.icon(key:const ValueKey('logout-confirm'),onPressed:()=>Navigator.pop(ctx,true),
          icon:const Icon(Icons.logout),label:const Text('Çıkış Yap'))]));
    if(yes==true&&mounted){await api.forget();widget.onUnpair();}
  }
  void openDemand()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>DemandPage(request:api.request)));
  Future<void> loadNotifications() async {
    if(!mounted || noticeLoading)return;
    if(!api.cloudMode){if(noticeFeed!=null)setState(()=>noticeFeed=null);return;}
    noticeLoading=true;
    final cloud=api.cloud;
    try {
      final fresh=await api.cloudNotificationFeed();
      if(mounted && api.cloudMode && identical(cloud,api.cloud))setState(()=>noticeFeed=fresh);
    }catch(_){
      if(mounted)setState(()=>noticeFeed=null);
    }finally{noticeLoading=false;}
  }
  List<Widget> notificationBody(){
    final feed=noticeFeed;
    if(feed==null)return [notice('Bildirimler şu anda alınamıyor.')];
    return [
      if(feed.stale)notice('Son eşitlenen bildirimler · güncellik doğrulanmadı.'),
      Row(children:[
        Expanded(child:Text('${feed.unreadCount} okunmamış · Son ${feed.items.length} bildirim')),
        if(feed.items.any((e)=>!e.read))TextButton.icon(key:const ValueKey('notifications-read-all'),
          onPressed:() async {
            try{await api.markNotificationsRead([for(final e in feed.items)if(!e.read)e.id]);}catch(_){}
            await loadNotifications();
          },
          icon:const Icon(Icons.done_all,size:18),label:const Text('Tümünü okundu say')),
      ]),
      if(feed.items.isEmpty)notice('Bildirim yok.'),
      for(final e in feed.items)Card(child:ListTile(
        leading:Icon(e.read?Icons.notifications_none:Icons.notifications_active_outlined),
        title:Text(e.title),
        subtitle:Text('${e.body}\n${e.createdAt.toUtc().add(const Duration(hours:3)).toString().substring(0,16)}'),
        trailing:Text(e.read?'Okundu':'Yeni'))),
    ];
  }
  /// The weekly payroll panel (§24.6) on Ana Sayfa: last week's Windows
  /// rows, read-only here; payments are recorded on the payroll page.
  Future<void> loadPayroll() async {
    try {
      final p=await api.request({'operation':'ownerPayroll'});
      if(mounted)setState((){payroll=p;payrollError=null;});
    } catch(_){
      if(mounted)setState(()=>payrollError='Maaş durumu alınamadı.');
    }
  }
  void openPayroll()=>Navigator.of(context).push(MaterialPageRoute<void>(
    builder:(_)=>OwnerPayrollPage(request:api.request,ibanOf:ibanOf,link:api.cloud))).then((_)=>loadPayroll());
  /// The person's own IBAN, for the payment form (cloud only).
  Future<String?> ibanOf(Object? employeeId) async {
    final c=api.cloud;
    if(c==null)return null;
    try{
      final p=rows((await loadProfiles(c))['team']).where((p)=>p['employeeId']==employeeId).firstOrNull;
      return '${p?['iban']??''}';
    }catch(_){return null;}
  }
  Widget payrollPanel(){
    final nc=context.nohut;
    final people=rows(payroll?['rows']).where((r)=>r['financialStatus']!='Çalışma kaydı yok').toList();
    final open=people.where((r)=>r['financialStatus']!='Ödendi').toList();
    final overdue=open.where((r)=>r['overdue']==true).length;
    final missing=people.where((r)=>r['rate']==null).length;
    final known=open.every((r)=>r['remainingCents'] is int);
    final left=open.fold<int>(0,(n,r)=>n+((r['remainingCents'] as int?)??0));
    final week=payroll?['weekStart'];
    return Card(key:const ValueKey('dash-payroll'),child:InkWell(onTap:openPayroll,borderRadius:BorderRadius.circular(18),child:Padding(
      padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[
          Icon(Icons.payments_outlined,color:nc.heading),const SizedBox(width:8),
          Expanded(child:Text(week is String?'Hafta ${WorkFormat.day(week)}':'Haftalık Maaş Ödemeleri',
            style:const TextStyle(fontWeight:FontWeight.w700,fontSize:15.5))),
          const Icon(Icons.chevron_right),
        ]),
        const SizedBox(height:8),
        if(payroll==null)Text(payrollError??'Yükleniyor…',style:TextStyle(color:nc.muted))
        else if(people.isEmpty)Text('Bu hafta için çalışma kaydı yok.',style:TextStyle(color:nc.muted))
        else Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
          Text(open.isEmpty?'Tüm ödemeler kaydedildi':known?'Kalan ${money(left)}':'Kalan: ücreti eksik kişiler var',
            style:TextStyle(fontWeight:FontWeight.w800,fontSize:18,color:nc.heading)),
          if(open.isNotEmpty)NohutPill('${open.length} kişi bekliyor',tone:NohutTone.warning),
          if(overdue>0)NohutPill('$overdue gecikti',tone:NohutTone.danger),
          if(missing>0)NohutPill('$missing ücret belirlenmedi',tone:NohutTone.neutral),
        ]),
      ]))));
  }
  bool get teamCloud=>api.cloudMode&&api.cloud!=null;
  /// One reading for both cards; it only refreshes while one is shown.
  TeamWeeks? _teamWeeks;
  TeamWeeks get teamWeeks=>_teamWeeks??=TeamWeeks(api.cloud!);
  Widget teamToday()=>ListenableBuilder(listenable:teamWeeks,builder:(_,_)=>TeamDayCard(weeks:teamWeeks));
  /// Everybody's week: plan, hours and the pay estimate.
  Widget teamPlan()=>teamCloud
    ?ListenableBuilder(listenable:teamWeeks,builder:(_,_)=>TeamPlanCard(weeks:teamWeeks,onOpenPayroll:openPayroll))
    :TeamWeekCard(overview:data,day:day,onOpenPayroll:openPayroll,
      loadDay:(d) async {try{return await api.overview(d);}catch(_){return api.cachedOverview(d);}});
  Widget teamPanel(){
    final nc=context.nohut;
    final team=data?['team'] is Map?data!['team'] as Map:const {};
    final planned=rows(team['planned']);
    final worked=rows(team['worked']);
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(data==null?'—':'Planlı ${planned.length} kişi · Çalışılan ${WorkFormat.hours(team['actualMinutes'])}',
        style:const TextStyle(fontWeight:FontWeight.w700,fontSize:15.5)),
      const SizedBox(height:6),
      if(data!=null&&planned.isEmpty)Text('Bu gün için planlı vardiya yok.',style:TextStyle(color:nc.muted)),
      for(final p in planned)Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Row(children:[
        Icon(Icons.schedule,size:17,color:nc.muted),const SizedBox(width:8),
        Expanded(child:Text('${p['employeeName']??''}',overflow:TextOverflow.ellipsis)),
        Text('${p['start']}–${p['end']}${p['endsNextDay']==true?' (+1)':''}',style:const TextStyle(fontWeight:FontWeight.w600)),
      ])),
      if(worked.isNotEmpty)...[
        const Divider(height:18),
        for(final w in worked)Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Row(children:[
          Icon(Icons.timer_outlined,size:17,color:nc.muted),const SizedBox(width:8),
          Expanded(child:Text('${w['name']??''}',overflow:TextOverflow.ellipsis)),
          Text('${WorkFormat.hours(w['minutes'])}${w['open']==true?' · çalışıyor':''}',style:const TextStyle(fontWeight:FontWeight.w600)),
        ])),
      ],
      const SizedBox(height:4),
      Text('Çalışılan saat personelin kendi Mesai kayıtlarından gelir.',style:TextStyle(color:nc.muted,fontSize:12.5)),
    ])));
  }
  Future<void> pickDay() async {
    final d=await showDatePicker(context:context,initialDate:ReportPeriod.parse(day),
      firstDate:DateTime(2000),lastDate:ReportPeriod.today());
    if(d==null||!mounted)return;
    final selected=ReportPeriod.day(d);
    if(selected==day)return;
    setState((){day=selected;data=null;dataYesterday=null;dataLastWeek=null;});
    // A timer refresh may have started while the date picker was open.
    await refresh(replace:true);
  }
  Future<void> loadGoogle([String? token]) async {
    if(googleBusy)return;
    setState((){googleBusy=true;googleError=null;});
    try {
      final fresh=await api.request({'operation':'ownerGoogle',if(token!=null)'pageToken':token});
      if(mounted)setState(()=>google=fresh);
    } catch(_){
      if(mounted)setState(()=>googleError='Google bilgileri alınamadı. Bağlantıyı ve Google yetkisini kontrol edin.');
    } finally{if(mounted)setState(()=>googleBusy=false);}
  }
  Future<void> reply(Json review) async {
    final c=TextEditingController();
    final value=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Google yorumuna yanıt'),
      content:TextField(controller:c,maxLines:5,maxLength:1000),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Vazgeç')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('Google’da Yayınla')),
      ]));
    await Future<void>.delayed(const Duration(milliseconds:250));c.dispose();
    if(!mounted||value==null||value.isEmpty)return;
    try {
      final r=await api.request({'operation':'ownerGoogleReply','reviewId':review['reviewId'],
        'comment':value,'confirmed':true});
      if(r['queued']==true){
        if(mounted)setState(()=>pendingReplies.add('${review['reviewId']}'));
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text(
          'Yanıt Nohut POS’a gönderildi. Google’da yayınlanınca burada görünür.')));
      } else {
        await loadGoogle();
      }
    } catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Yanıt doğrulanamadı.')));}
  }
  Future<void> loadPlatformReviews() async {
    if(reviewsBusy)return;
    if(!api.cloudMode){setState(()=>platformReviews={'reviews':entries('reviews')});return;}
    setState((){reviewsBusy=true;reviewsError=null;});
    try {
      final fresh=await api.request({'operation':'ownerPlatformReviews'});
      if(mounted)setState(()=>platformReviews=fresh);
    } catch(e){
      if(mounted)setState(()=>reviewsError=e is FormatException?e.message:'Yorumlar alınamadı.');
    } finally{if(mounted)setState(()=>reviewsBusy=false);}
  }
  Future<void> loadMarket() async {
    if(marketBusy)return;
    if(!api.cloudMode){setState(()=>market={'items':entries('market')});return;}
    setState((){marketBusy=true;marketError=null;});
    try {
      final fresh=await api.request({'operation':'ownerMarket'});
      if(mounted)setState(()=>market=fresh);
    } catch(e){
      if(mounted)setState(()=>marketError=e is FormatException?e.message:'Market fiyatları alınamadı.');
    } finally{if(mounted)setState(()=>marketBusy=false);}
  }
  static String shortTime(Object? iso){
    final t=DateTime.tryParse('${iso??''}')?.toLocal();
    if(t==null)return '';
    String two(int v)=>v.toString().padLeft(2,'0');
    return '${two(t.day)}.${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
  }
  static int stars(Object? v)=>switch('$v'){'ONE'=>1,'TWO'=>2,'THREE'=>3,'FOUR'=>4,'FIVE'=>5,_=>int.tryParse('$v')??0};
  static const _groups=<(String,List<String>)>[
    ('Operasyon',['dashboard','tables','all-orders','online','platform','open-accounts','payments','recipes']),
    ('Müşteri',['reviews','google','qr-menu']),
    ('Yönetim',['staff','reports','finance','market-prices','settings']),
  ];
  /// §24.3 bottom bar on phones: Ana Sayfa / Satışlar / Finans / Personel /
  /// Daha Fazla (the full section list in the drawer).
  static const _bar=<(String,String,IconData)>[
    ('dashboard','Ana Sayfa',Icons.home_outlined),
    ('tables','Satışlar',Icons.point_of_sale_outlined),
    ('finance','Finans',Icons.account_balance_wallet_outlined),
    ('staff','Personel',Icons.badge_outlined),
  ];
  final scaffoldKey=GlobalKey<ScaffoldState>();
  String sectionLabel(String id)=>switch(id){
    'dashboard'=>'Ana Sayfa','staff'=>'Personel','all-orders'=>'Tüm Siparişler','recipes'=>'Tarifler',
    _=>managementSections.where((p)=>p.$1==id).map((p)=>p.$2).firstOrNull??id};
  void go(String id){
    setState(()=>section=id);
    if(id=='google'||id=='reviews')unawaited(loadGoogle());
    if(id=='reviews')unawaited(loadPlatformReviews());
    if(id=='market-prices')unawaited(loadMarket());
    if(id=='staff'&&payroll==null)unawaited(loadPayroll());
  }
  void openPos([(Json,LiveAct)? start])=>Navigator.of(context).push(MaterialPageRoute<void>(
    settings:fullWindow,builder:(_)=>StaffHome(controller:widget.controller,onUnpair:(){},ownerMode:true,ownerName:whoName,start:start)));
  Future<void> showAccount(OpenAccount a)=>showOpenAccount(context,a,onOrder:(_)=>openPos(),onPrint:()async{
    final error=await widget.controller.orderAction({'requestId':requestId(),'expectedRevision':widget.controller.revision,
      'staffId':widget.controller.api.sessionEmployeeId,'action':'printAccount','orderId':a.anyOrderId,'expectedDueCents':a.posDueCents});
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(error??'${a.name} · hesap fişi yazıcıya gönderildi ✓')));
  });
  /// Side menu on a computer, the same as in the Nohut POS.
  Widget deskMenu()=>DeskSideBar(keyPrefix:'owner-nav-',selected:section,person:whoName,online:!offline,
    status:offline?'Çevrimdışı kopya':(api.cloudMode?'Bulut bağlı':'Windows bağlı'),
    onLogout:api.cloudMode?confirmLogout:null,
    groups:[for(final (label,ids) in _groups)(label,[
      for(final id in ids)
        if(id=='staff')(id:id,icon:Icons.badge_outlined,label:'Personel',badge:0,onTap:()=>pick(id))
        else if(id=='recipes')...[if(api.cloud!=null)(id:id,icon:Icons.soup_kitchen_outlined,label:sectionLabel(id),badge:0,onTap:()=>pick(id))]
        else if(id=='all-orders')(id:id,icon:Icons.receipt_long_outlined,label:sectionLabel(id),badge:0,onTap:()=>pick(id))
        else if(managementSections.indexWhere((x)=>x.$1==id)>=0)
          (id:id,icon:icons[managementSections.indexWhere((x)=>x.$1==id)],label:sectionLabel(id),badge:0,onTap:()=>pick(id)),
    ])]);
  void pick(String id){DeskMenu.home(context);go(id);}
  Widget menu(bool drawer){
    final nc=context.nohut,scheme=Theme.of(context).colorScheme;
    Widget item(String id,String label,IconData icon){
      final selected=section==id;
      return Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:1),child:ListTile(
        key:ValueKey('owner-nav-'+id),dense:true,selected:selected,
        selectedTileColor:scheme.secondaryContainer,selectedColor:scheme.onSecondaryContainer,
        shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
        leading:Icon(icon,color:selected?scheme.onSecondaryContainer:nc.muted),
        title:Text(label,style:TextStyle(fontSize:14.5,
          fontWeight:selected?FontWeight.w700:FontWeight.w500,color:selected?scheme.onSecondaryContainer:nc.ink)),
        onTap:(){
          if(drawer)Navigator.pop(context);
          go(id);
        }));
    }
    // Material, not ColoredBox: the selected tile and ink must paint on it.
    return Material(color:nc.card,child:SafeArea(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Container(margin:const EdgeInsets.all(12),padding:const EdgeInsets.all(14),
        decoration:BoxDecoration(color:nc.brandPanel,borderRadius:BorderRadius.circular(20)),
        child:Row(children:[
          Container(decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:NohutStyle.gold,width:1.5)),
            child:ClipOval(child:Image.asset('assets/nohut-logo.webp',width:44,height:44))),
          const SizedBox(width:12),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('Nohut Falafel',style:TextStyle(color:Colors.white,fontFamily: 'Bree', fontFamilyFallback: ['Marhey'],fontSize:19)),
            Text(whoName,maxLines:1,overflow:TextOverflow.ellipsis,
              style:const TextStyle(color:Color(0xffe2c47e),fontSize:13,fontWeight:FontWeight.w600)),
          ])),
        ])),
      Expanded(child:SingleChildScrollView(padding:const EdgeInsets.only(bottom:12),child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        for(final (label,ids) in _groups)...[
          Padding(padding:const EdgeInsets.fromLTRB(24,14,24,6),child:Text(upperTr(label),
            style:TextStyle(fontSize:11.5,letterSpacing:1.1,fontWeight:FontWeight.w700,color:nc.muted))),
          for(final id in ids)
            if(id=='staff')item('staff','Personel',Icons.badge_outlined)
            else if(id=='recipes')...[if(api.cloud!=null)item(id,sectionLabel(id),Icons.soup_kitchen_outlined)]
            else if(id=='all-orders')item(id,sectionLabel(id),Icons.receipt_long_outlined)
            else if(managementSections.indexWhere((x)=>x.$1==id)>=0)
              item(id,sectionLabel(id),icons[managementSections.indexWhere((x)=>x.$1==id)]),
        ],
      ]))),
      Padding(padding:const EdgeInsets.fromLTRB(16,4,16,14),child:Row(children:[
        Icon(offline?Icons.cloud_off_outlined:Icons.cloud_done_outlined,size:16,color:offline?nc.warning:nc.success),
        const SizedBox(width:6),
        Expanded(child:Text(offline?'Çevrimdışı kopya':(api.cloudMode?'Bulut bağlı':'Windows bağlı'),style:TextStyle(color:nc.muted,fontSize:13))),
        if(api.cloudMode)TextButton.icon(key:ValueKey(drawer?'drawer-logout':'side-logout'),
          style:TextButton.styleFrom(foregroundColor:nc.danger,visualDensity:VisualDensity.compact),
          onPressed:(){if(drawer)Navigator.pop(context);confirmLogout();},
          icon:const Icon(Icons.logout,size:18),label:const Text('Çıkış Yap')),
      ])),
    ])));
  }
  String amount(Object? v)=>v is int?money(v):'—';
  List<Json> entries(String key)=>rows(data?[key]);
  Widget title(String text)=>NohutSection(text);
  Widget line(String label,String subtitle,[String? trailing])=>Card(child:ListTile(
    title:Text(label,style:const TextStyle(fontWeight:FontWeight.w600)),subtitle:Text(subtitle),
    trailing:trailing==null?null:Text(trailing,style:const TextStyle(fontWeight:FontWeight.w700,fontSize:15))));
  Widget notice(String text)=>Padding(padding:const EdgeInsets.symmetric(vertical:10,horizontal:4),child:Row(
    crossAxisAlignment:CrossAxisAlignment.start,children:[
      Icon(Icons.info_outline,size:17,color:context.nohut.muted),const SizedBox(width:8),
      Expanded(child:Text(text,style:TextStyle(color:context.nohut.muted,fontSize:13.5))),
    ]));
  IconData sourceIcon(Json o)=>switch('${o['source']}'){
    'Masa'=>Icons.table_restaurant_outlined,'Gel-Al'=>Icons.takeout_dining_outlined,_=>Icons.delivery_dining_outlined};
  Widget orderTile(Json o)=>Card(child:ListTile(
    leading:CircleAvatar(backgroundColor:Theme.of(context).colorScheme.secondaryContainer,
      foregroundColor:Theme.of(context).colorScheme.onSecondaryContainer,child:Icon(sourceIcon(o),size:20)),
    title:Text(orderName(o),style:const TextStyle(fontWeight:FontWeight.w700)),
    subtitle:Text([if('${o['status']??o['serviceStatus']??''}'.isNotEmpty)o['status']!=null?onlineStatusLabel(o):'${o['serviceStatus']}',
      if('${o['owner']??''}'.isNotEmpty)'${o['owner']}'].join(' · ')),
    trailing:Text(amount(o['totalCents']),style:const TextStyle(fontWeight:FontWeight.w700,fontSize:15))));
  String orderName(Json o)=>o['source']=='Masa'?'Masa '+o['table'].toString():
    (o['source']??'').toString()+' #'+(o['dailyNumber']??o['orderNumber']??o['id']??'').toString();
  List<Widget> orderList(String key)=>[
    if(entries(key).isEmpty)const Card(child:NohutEmpty(icon:Icons.receipt_long_outlined,message:'Kayıt yok veya henüz eşitlenmedi.')),
    for(final o in entries(key))orderTile(o),
  ];
  List<Widget> stats()=>[
    title('Personel performansı'),
    for(final p in entries('staff'))line((p['name']??'').toString(),
      'Masa: '+p['tableOrders'].toString()+' · Gel-Al: '+p['pickupOrders'].toString()+
      ' · Ek: '+p['extraBatches'].toString(),amount(p['ownedCents'])),
    title('Saatlik yoğunluk'),
    hourly(),
  ];
  List<int> get rowsHours=>data?['hourly'] is List?(data!['hourly'] as List).whereType<int>().toList():[];
  int get maxHour=>rowsHours.fold<int>(1,(a,b)=>a>b?a:b);
  static const _months=['Oca','Şub','Mar','Nis','May','Haz','Tem','Ağu','Eyl','Eki','Kas','Ara'];
  String dayLabel(String d){final x=ReportPeriod.parse(d);return '${x.day} ${_months[x.month-1]} ${x.year}';}
  /// Orders per hour from the Windows record; an empty day says so instead
  /// of drawing a flat chart.
  Widget hourly(){
    final h=rowsHours;
    if(h.isEmpty||h.every((v)=>v==0)){
      return const Card(child:NohutEmpty(icon:Icons.bar_chart_outlined,message:'Bu gün için saatlik sipariş kaydı yok.'));
    }
    final first=h.indexWhere((v)=>v>0),last=h.lastIndexWhere((v)=>v>0);
    final from=(first-1).clamp(0,23),to=(last+1).clamp(0,23);
    final peak=h.indexOf(maxHour);
    final nc=context.nohut,scheme=Theme.of(context).colorScheme;
    return Card(child:Padding(padding:const EdgeInsets.fromLTRB(14,14,14,10),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('En yoğun saat ${peak.toString().padLeft(2,'0')}:00 · $maxHour sipariş',
          style:TextStyle(color:nc.muted,fontSize:13,fontWeight:FontWeight.w600)),
        const SizedBox(height:12),
        SizedBox(height:120,child:Row(crossAxisAlignment:CrossAxisAlignment.end,children:[
          for(var i=from;i<=to;i++)Expanded(child:Padding(padding:const EdgeInsets.symmetric(horizontal:2),
            child:Column(mainAxisAlignment:MainAxisAlignment.end,children:[
              Flexible(child:FractionallySizedBox(heightFactor:h[i]==0?0.02:h[i]/maxHour,child:Container(
                decoration:BoxDecoration(color:i==peak?scheme.secondary:scheme.primary.withValues(alpha:.75),
                  borderRadius:const BorderRadius.vertical(top:Radius.circular(6)))))),
              const SizedBox(height:4),
              Text(i.toString().padLeft(2,'0'),style:TextStyle(fontSize:10.5,color:nc.muted)),
            ]))),
        ])),
      ])));
  }
  List<Widget> googleContent(){
    final nc=context.nohut;
    final g=google;
    final canReply=!offline&&(api.cloudMode ? (g?['canReply']==true) : true);
    Widget starRow(int n,{double size=16})=>Row(mainAxisSize:MainAxisSize.min,children:[
      for(var i=1;i<=5;i++)Icon(i<=n?Icons.star_rounded:Icons.star_outline_rounded,size:size,color:NohutStyle.gold)]);
    final avg=g?['averageRating'];
    return [
      Row(children:[
        Expanded(child:Text(g?['updatedAt']!=null?'Son güncelleme: '+shortTime(g!['updatedAt']):'',
          style:TextStyle(color:nc.muted,fontSize:12.5))),
        OutlinedButton.icon(key:const ValueKey('google-refresh'),onPressed:googleBusy?null:()=>loadGoogle(),
          icon:const Icon(Icons.refresh),label:const Text('Yenile')),
      ]),
      if(googleBusy)const LinearProgressIndicator(),
      if(googleError!=null)notice(googleError!),
      if(g?['empty']==true)notice('Google verisi henüz gelmedi. Nohut POS açık ve Google bağlıyken birkaç dakika içinde burada görünür.')
      else if(g?['connected']==false)notice('Google İşletme Profili Nohut POS’ta bağlı değil.'),
      if(g?['connected']==true)...[
        Card(key:const ValueKey('google-summary'),child:Padding(padding:const EdgeInsets.all(16),child:Row(children:[
          Container(width:56,height:56,alignment:Alignment.center,
            decoration:BoxDecoration(color:nc.successSoft,borderRadius:BorderRadius.circular(14)),
            child:Text(avg is num?avg.toStringAsFixed(1):'—',style:TextStyle(fontSize:22,fontWeight:FontWeight.w800,color:nc.heading))),
          const SizedBox(width:14),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text((g!['profile'] as Map?)?['title']?.toString()??'Google İşletme Profili',
              style:const TextStyle(fontWeight:FontWeight.w700,fontSize:16)),
            const SizedBox(height:4),
            starRow(avg is num?avg.round():0,size:18),
            const SizedBox(height:2),
            Text('${g['totalReviewCount']??0} yorum',style:TextStyle(color:nc.muted)),
          ])),
        ]))),
        for(final r in rows(g['reviews']))Card(key:ValueKey('google-review-${r['reviewId']}'),child:Padding(
          padding:const EdgeInsetsDirectional.fromSTEB(16,12,8,8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Row(children:[starRow(stars(r['starRating'])),const SizedBox(width:8),
              Text(shortTime(r['createTime']),style:TextStyle(color:nc.muted,fontSize:12.5))]),
            if('${r['comment']??''}'.isNotEmpty)Padding(padding:const EdgeInsetsDirectional.only(top:6,end:8),
              child:Text('${r['comment']}')),
            if((r['reviewReply'] as Map?)?['comment'] is String)Container(
              margin:const EdgeInsetsDirectional.only(top:8,end:8),padding:const EdgeInsets.all(10),
              decoration:BoxDecoration(color:nc.successSoft,borderRadius:BorderRadius.circular(10)),
              child:Text('Yanıtınız: '+((r['reviewReply'] as Map)['comment'] as String),style:const TextStyle(fontSize:13.5)))
            else if(pendingReplies.contains('${r['reviewId']}'))Padding(padding:const EdgeInsets.only(top:8),
              child:Text('Yanıt Nohut POS’ta yayınlanıyor…',style:TextStyle(color:nc.muted,fontSize:13))),
            Align(alignment:AlignmentDirectional.centerEnd,child:TextButton.icon(
              key:ValueKey('google-reply-${r['reviewId']}'),
              onPressed:canReply?()=>reply(r):null,icon:const Icon(Icons.reply,size:18),
              label:Text((r['reviewReply'] as Map?)?['comment'] is String?'Yanıtı Düzenle':'Yanıtla'))),
          ]))),
        if(g['nextPageToken'] is String)
          TextButton(onPressed:googleBusy?null:()=>loadGoogle(g['nextPageToken'] as String),child:const Text('Sonraki yorumlar')),
        if(api.cloudMode&&g['canReply']!=true)notice('Yorumlara yanıt için “Google yorumlarına yanıt” yetkisi gerekir.'),
      ],
      notice('Yanıtlar Nohut POS’taki Google bağlantısıyla yayınlanır; Google şifresi telefona hiç gelmez.'),
    ];
  }
  List<Widget> platformReviewsContent(){
    final nc=context.nohut;
    final pr=platformReviews;
    final all=rows(pr?['reviews']);
    num? score(Object? v)=>v is num?v:null;
    // Every score is in tenths of a star (45 = 4,5 ★), as on the Windows page;
    // same whole-star bucket as its distribution.
    int starsOf(Json r){final a=score(r['average']);return a==null?0:((a.toInt()+5)~/10).clamp(1,5);}
    String star(Object? v)=>((v as num)/10).toStringAsFixed(1);
    final shown=[for(final r in all)if((reviewStarFilter==0||starsOf(r)==reviewStarFilter)
      &&(reviewPlatform==null||r['platform']==reviewPlatform))r];
    final avg=score(pr?['average10']);
    String replyLabel(Object? s)=>switch('$s'){
      'answered'=>'Yanıtlandı','pendingApproval'=>'Onay bekliyor','rejected'=>'Reddedildi','external'=>'Panelden yanıtlanır',_=>'Yanıt bekliyor'};
    Color replyColor(Object? s)=>switch('$s'){
      'answered'=>nc.success,'rejected'=>nc.danger,'pendingApproval'=>nc.warning,_=>nc.muted};
    Widget starRow(int n)=>Row(mainAxisSize:MainAxisSize.min,children:[
      for(var i=1;i<=5;i++)Icon(i<=n?Icons.star_rounded:Icons.star_outline_rounded,size:16,color:NohutStyle.gold)]);
    return [
      if(pr?['updatedAt']!=null)Text('Son güncelleme: '+shortTime(pr!['updatedAt']),style:TextStyle(color:nc.muted,fontSize:12.5)),
      if(reviewsBusy)const LinearProgressIndicator(),
      if(reviewsError!=null)notice(reviewsError!),
      if(pr?['empty']==true)notice('Trendyol yorumları henüz gelmedi. Birkaç dakika içinde burada görünür.'),
      if(all.isNotEmpty)Card(key:const ValueKey('tgo-review-summary'),child:Padding(padding:const EdgeInsets.all(16),child:Row(children:[
        Container(width:56,height:56,alignment:Alignment.center,
          decoration:BoxDecoration(color:nc.successSoft,borderRadius:BorderRadius.circular(14)),
          child:Text(avg==null?'—':star(avg),style:TextStyle(fontSize:22,fontWeight:FontWeight.w800,color:nc.heading))),
        const SizedBox(width:14),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(all.any((r)=>r['platform']!=null&&r['platform']!='trendyol_go')?'Tüm platformlar · 5 üzerinden':'Trendyol Go · 5 üzerinden',style:TextStyle(fontWeight:FontWeight.w700,fontSize:15)),
          const SizedBox(height:4),
          Text('${pr?['total']??all.length} yorum · ${pr?['waiting']??0} yanıt bekliyor · ${pr?['unread']??0} okunmamış',
            style:TextStyle(color:nc.muted)),
        ])),
      ]))),
      if(all.isNotEmpty)SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
        for(final s in [0,5,4,3,2,1])Padding(padding:const EdgeInsetsDirectional.only(end:6),child:ChoiceChip(
          key:ValueKey('tgo-stars-$s'),
          avatar:s==0?null:const Icon(Icons.star_rounded,size:16,color:NohutStyle.gold),
          label:Text(s==0?'Tümü':'$s · ${(pr?['distribution'] as Map?)?['$s']??0}'),
          selected:reviewStarFilter==s,onSelected:(_)=>setState(()=>reviewStarFilter=s))),
      ])),
      if(all.isNotEmpty)SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[
        for(final p in [null,'trendyol_go','yemeksepeti','migros_yemek'])Padding(padding:const EdgeInsetsDirectional.only(end:6),child:ChoiceChip(
          key:ValueKey('review-platform-${p??'all'}'),
          label:Text(p==null?'Tüm platformlar':'${reviewPlatformName(p)} · ${all.where((r)=>r['platform']==p).length}'),
          selected:reviewPlatform==p,onSelected:(_)=>setState(()=>reviewPlatform=p))),
      ])),
      for(final r in shown.take(60))Card(key:ValueKey('tgo-review-${r['reviewId']}'),child:Padding(
        padding:const EdgeInsets.fromLTRB(16,12,16,12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            if(r['average']!=null)...[starRow(starsOf(r)),const SizedBox(width:8)],
            Expanded(child:Text('${reviewPlatformName(r['platform'])} · ${shortTime(r['createdAt'])}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:nc.muted,fontSize:12.5))),
            Text(replyLabel(r['replyStatus']),style:TextStyle(color:replyColor(r['replyStatus']),fontWeight:FontWeight.w700,fontSize:12.5)),
          ]),
          if(r['flavor']!=null||r['service']!=null||r['delivery']!=null)Padding(padding:const EdgeInsets.only(top:4),
            child:Text([if(r['flavor']!=null)'Lezzet ${star(r['flavor'])}',if(r['service']!=null)'Servis ${star(r['service'])}',
              if(r['delivery']!=null)'Teslimat ${star(r['delivery'])}'].join(' · '),style:TextStyle(color:nc.muted,fontSize:12.5))),
          if('${r['comment']??''}'.isNotEmpty)Padding(padding:const EdgeInsets.only(top:6),child:Text('${r['comment']}')),
          if(r['products'] is List&&(r['products'] as List).isNotEmpty)Padding(padding:const EdgeInsets.only(top:4),
            child:Text((r['products'] as List).join(', '),style:TextStyle(color:nc.muted,fontSize:12.5))),
          if('${r['replyText']??''}'.isNotEmpty)Container(
            margin:const EdgeInsets.only(top:8),padding:const EdgeInsets.all(10),
            decoration:BoxDecoration(color:nc.successSoft,borderRadius:BorderRadius.circular(10)),
            child:Text('Yanıtınız: ${r['replyText']}',style:const TextStyle(fontSize:13.5))),
        ]))),
      if(all.isEmpty&&!reviewsBusy&&pr?['empty']!=true)notice('Trendyol yorumu yok.'),
      if(all.isNotEmpty)notice('Trendyol yorumlarına yanıt Nohut POS › Geri Bildirimler’den yayınlanır.'),
    ];
  }
  List<Widget> marketContent(){
    final nc=context.nohut;
    final items=api.cloudMode?rows(market?['items']):entries('market');
    final up=items.where((p)=>p['priceCents'] is int&&p['previousPriceCents'] is int&&(p['priceCents'] as int)>(p['previousPriceCents'] as int)).length;
    final down=items.where((p)=>p['priceCents'] is int&&p['previousPriceCents'] is int&&(p['priceCents'] as int)<(p['previousPriceCents'] as int)).length;
    Widget chip(String text,Color c,[IconData? icon])=>Container(padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),
      decoration:BoxDecoration(color:c.withValues(alpha:.12),borderRadius:BorderRadius.circular(20)),
      child:Row(mainAxisSize:MainAxisSize.min,children:[
        if(icon!=null)...[Icon(icon,size:14,color:c),const SizedBox(width:3)],
        Text(text,style:TextStyle(color:c,fontWeight:FontWeight.w700,fontSize:12.5))]));
    return [
      Row(children:[
        Expanded(child:Wrap(spacing:8,runSpacing:6,children:[
          chip('${items.length} ürün',nc.heading),
          if(up>0)chip('$up zamlandı',nc.danger,Icons.arrow_upward_rounded),
          if(down>0)chip('$down ucuzladı',nc.success,Icons.arrow_downward_rounded),
        ])),
        if(api.cloudMode)IconButton(key:const ValueKey('market-refresh'),tooltip:'Yenile',
          onPressed:marketBusy?null:loadMarket,icon:const Icon(Icons.refresh)),
      ]),
      if(market?['updatedAt']!=null)Padding(padding:const EdgeInsets.only(top:4),
        child:Text('Son güncelleme: '+shortTime(market!['updatedAt']),style:TextStyle(color:nc.muted,fontSize:12.5))),
      if(marketBusy)const LinearProgressIndicator(),
      if(marketError!=null)notice(marketError!),
      const SizedBox(height:8),
      for(final p in items)(){
        final now=p['priceCents'],before=p['previousPriceCents'];
        final diff=now is int&&before is int&&before>0?(now-before)*100/before:null;
        final color=diff==null||diff==0?nc.muted:(diff>0?nc.danger:nc.success);
        return Card(key:ValueKey('market-item-${p['key']}'),child:ListTile(
          leading:CircleAvatar(backgroundColor:nc.successSoft,foregroundColor:nc.heading,
            child:const Icon(Icons.shopping_basket_outlined,size:20)),
          title:Text('${p['title']??''}',style:const TextStyle(fontWeight:FontWeight.w600)),
          subtitle:Text([if('${p['market']??''}'.isNotEmpty)'${p['market']}',if('${p['unit']??''}'.isNotEmpty)'${p['unit']}',
            if(p['lastCheckedAt']!=null)shortTime(p['lastCheckedAt'])].join(' · ')),
          trailing:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.end,children:[
            Text(amount(now),style:const TextStyle(fontWeight:FontWeight.w800,fontSize:15)),
            if(diff!=null&&diff!=0)Row(mainAxisSize:MainAxisSize.min,children:[
              Icon(diff>0?Icons.arrow_upward_rounded:Icons.arrow_downward_rounded,size:14,color:color),
              Text('%${diff.abs().toStringAsFixed(1)}',key:ValueKey('market-diff-${p['key']}'),
                style:TextStyle(color:color,fontSize:12.5,fontWeight:FontWeight.w700))]),
          ])));
      }(),
      if(items.isEmpty&&!marketBusy)notice(api.cloudMode&&market?['empty']==true
        ?'Market fiyatları henüz gelmedi. Nohut POS açıkken birkaç dakika içinde burada görünür.'
        :'Takip edilen ürün yok. Nohut POS › Market Fiyat Takibi’nden ürün ekleyin.'),
      notice('Fiyatlar Nohut POS’taki takip listesinden gelir; yeni ürün takibi POS’tan eklenir.'),
    ];
  }
  List<Widget> body(){
    switch(section){
      case 'notifications':return notificationBody();
      case 'dashboard':
        final isToday=day==ReportPeriod.day(ReportPeriod.today());
        // Two columns: the falafel and money cards fill the shorter side.
        final width=MediaQuery.sizeOf(context).width,two=width-(isDesk(context)?menuWidth(width):0)>=800;
        final kitchen=api.cloud!=null?KitchenCard(key:ValueKey('kitchen-of-$day'),link:api.cloud!,day:isToday?null:day):null;
        final money=api.cloudMode&&api.cloud!=null?MoneyCard(key:const ValueKey('dash-money'),link:api.cloud!,team:true):null;
        final silent=api.cloudMode?posSilence(noticeFeed):null;
        return [
        if(silent!=null)KeyedSubtree(key:const ValueKey('pos-silent'),child:notice(silent)),
        // Owner 2026-12-23: the orders of this moment first, with their buttons.
        // Side by side on a computer and a tablet (owner 2026-12-24).
        BalancedCards(children:[
        const HearReviewsCard(),
        if(isToday)ListenableBuilder(listenable:widget.controller,builder:(context,_)=>LiveOrdersCard(
          orders:liveOrders(orders:widget.controller.orders,platforms:rows(widget.controller.state['trendyolGoOrders']),
            accounts:widget.controller.accounts,now:DateTime.now()),
          refused:refusedOrders(rows(widget.controller.state['waitingOrders'])),
          now:DateTime.now(),enabled:widget.controller.online,
          onAct:(o,act){if(widget.controller.online)openPos((o,act));},
          onPlatform:(o)=>showPlatformOrder(context,o,cloud:api.cloudMode),
          onAll:()=>go('tables'))),
        // Owner 2026-12-23: who works now, comes today, tomorrow, this week.
        if(teamCloud)teamToday(),
        // No Mesai card here: the manager does not clock in (owner 2026-12-22).
        // Quick actions (owner 2026-12-24): the recipes too, without a card.
        Row(children:[
            Expanded(child:FilledButton.tonalIcon(key:const ValueKey('dash-menu-qr'),onPressed:()=>openMenuQr(context),
              icon:const Icon(Icons.qr_code_2),label:const FittedBox(fit:BoxFit.scaleDown,child:Text('QR Menü',maxLines:1)))),
            if(api.cloud!=null)...[const SizedBox(width:10),
              Expanded(child:FilledButton.tonalIcon(key:const ValueKey('dash-recipes'),onPressed:()=>go('recipes'),
                icon:const Icon(Icons.soup_kitchen_outlined),label:const FittedBox(fit:BoxFit.scaleDown,child:Text('Tarifler',maxLines:1))))],
          ]),
        if(two)...[?kitchen,?money],
        ]),
        const SizedBox(height:12),
        CloudOverview(
          kitchen:two?null:kitchen,
          today:data,yesterday:dataYesterday,lastWeek:dataLastWeek,isToday:isToday,
          onNavigate:(id){if(id=='demand'){if(!offline)openDemand();}else{go(id);}},
          platformPanel:PlatformQuickCard(source:platforms,offline:offline,onOpen:()=>go('platform')),
          hourly:hourly(),
          recent:orderList('orders').reversed.take(6).toList(),
          day:day,
          loadDay:(d) async {try{return await api.overview(d);}catch(_){return api.cachedOverview(d);}},
        ),
        const SizedBox(height:12),
        BalancedCards(children:[
          teamPlan(),
          Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[title('Haftalık Maaş Ödemeleri'),payrollPanel()]),
          if(!two)?money,
          if(!teamCloud)Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[title(isToday?'Bugün ekip':'Ekip · ${dayLabel(day)}'),teamPanel()]),
        ]),
      ];
      case 'tables':
        final live=widget.controller.orders;
        return [
        // Owner 2026-12-19: Masalar & Siparişler like the Windows POS.
        TablesSummary(orders:live,now:DateTime.now()),
        const SizedBox(height:12),
        FilledButton.icon(key:const ValueKey('owner-open-pos'),onPressed:widget.controller.online?openPos:null,
          icon:const Icon(Icons.table_restaurant),label:const Text('Masa Planı · Sipariş Al · Ödeme')),
        if(!widget.controller.online)notice('Bağlantı yok. Sipariş işlemleri için internet gerekir.'),
        DeskSplit(left:[OpenOrderLists(orders:live,now:DateTime.now(),onTap:(_){if(widget.controller.online)openPos();},
          accounts:widget.controller.accounts,onAccount:showAccount)],
          right:[title('Bugünkü siparişler'),...orderList('orders')]),
      ];
      case 'staff':return [
        DeskActions([
        FilledButton.icon(key:const ValueKey('staff-payroll'),onPressed:openPayroll,
          icon:const Icon(Icons.payments_outlined),label:const Text('Haftalık Maaş Ödemeleri')),
        OutlinedButton.icon(key:const ValueKey('staff-team-performance'),
          onPressed:offline?null:()=>Navigator.of(context).push(MaterialPageRoute<void>(
            builder:(_)=>TeamPerformancePage(request:api.request))),
          icon:const Icon(Icons.insights_outlined),label:const Text('Ekip Performansı')),
        if(api.cloudMode&&api.cloud!=null)
          OutlinedButton.icon(key:const ValueKey('staff-profiles'),
            onPressed:offline?null:()=>Navigator.of(context).push(MaterialPageRoute<void>(
              builder:(_)=>TeamProfilesPage(link:api.cloud!))),
            icon:const Icon(Icons.contact_page_outlined),label:const Text('Personel Bilgileri · IBAN')),
        ]),
        DeskSplit(left:[
        if(api.cloudMode&&api.cloud!=null)...[const SizedBox(height:12),MoneyCard(link:api.cloud!,team:true)],
        title('Maaş durumu'),
        payrollPanel(),
        ],right:[
        if(teamCloud)teamToday()
        else ...[title(day==ReportPeriod.day(ReportPeriod.today())?'Bugün ekip':'Ekip · ${dayLabel(day)}'),teamPanel()],
        const SizedBox(height:12),
        teamPlan(),
        title('Personel Listesi'),
        for(final p in entries('employees').where((p)=>p['active']!=false))
          line((p['name']??'').toString(),(p['role']??'').toString()),
        if(data!=null&&entries('employees').isEmpty)notice('Personel kaydı yok veya henüz eşitlenmedi.'),
        ]),
        notice('Mesai düzeltme, ücretler, kullanıcılar, yetkiler ve cihazlar Windows POS’ta yönetilir (Personel bölümü).'),
      ];
      case 'all-orders':return [OrdersLedger(link:api.cloud,day:ReportPeriod.day(ReportPeriod.today()))];
      case 'recipes':return [if(api.cloud case final link?)RecipeList(link:link)];
      case 'platform':return [PlatformPage(source:platforms,offline:offline)];
      // Owner 2026-12-19: Sipariş Merkezi lanes like the Windows POS.
      case 'online':return [
        OnlineBoard(orders:entries('online'),now:DateTime.now(),
          onTap:(o)=>showPlatformOrder(context,o,cloud:api.cloudMode)),
        notice(api.cloudMode?'Trendyol Go siparişleri doğrudan Trendyol’dan gelir, Nohut POS kapalıyken de. Kabul Et / Hazır Nohut POS’tan veya Trendyol ekranından yapılır.':'Kabul Et / Hazır işlemleri Masalar & Siparişler › Siparişler ekranından yapılır; platform ayarları Nohut POS’tadır.'),
      ];
      case 'reviews':return [
        DeskSplit(left:[title('Google yorumları'),...googleContent()],
          right:[title('Platform yorumları'),...platformReviewsContent()]),
      ];
      case 'google':return googleContent();
      case 'qr-menu':return [
        Card(child:ListTile(
          key:const ValueKey('open-menu-admin'),
          leading:const Icon(Icons.restaurant_menu_outlined),
          title:const Text('Menü Yönetimi',style:TextStyle(fontWeight:FontWeight.w700)),
          subtitle:const Text('Ürünler, fiyatlar, stok, QR görünürlüğü, fotoğraf, kategoriler, kampanyalar · '
            'önizle ve yayınla'),
          trailing:const Icon(Icons.chevron_right),
          onTap:offline?null:()=>Navigator.of(context).push(menuAdminRoute(api)))),
        notice('Yayınlama, gözden geçirip onayladığınızda Windows’taki anahtarla yapılır; telefonda anahtar tutulmaz. '
          'Uzaktan (bulut) menü düzenleme henüz hazır değil.'),
        title('Windows POS menüsü'),...(){
          // Cloud: the same synced menu the order screen uses (owner 2026-12-21: list was empty).
          final items=entries('menu').isNotEmpty?entries('menu'):widget.controller.products;
          if(items.isEmpty)return [notice(widget.controller.online?'Menü henüz eşitlenmedi.':'Bağlantı yok.')];
          final byCat=<String,List<Json>>{};
          for(final p in items){byCat.putIfAbsent((p['category']??'Diğer').toString(),()=><Json>[]).add(p);}
          return [
            Text('${items.length} ürün · ${byCat.length} kategori',key:const ValueKey('cloud-menu-count'),
              style:TextStyle(color:context.nohut.muted)),
            for(final c in byCat.entries)ExpansionTile(key:ValueKey('cloud-menu-cat-${c.key}'),
              tilePadding:EdgeInsets.zero,title:Text('${menuCategoryLabel(c.key)} (${c.value.length})',style:const TextStyle(fontWeight:FontWeight.w700)),
              children:[for(final p in c.value)line((p['name']??'').toString(),'',
                p['price'] is num?money(asCents(p['price'])):'—')]),
          ];
        }(),
      ];
      // Owner 2026-12-19: Açık Hesaplar and Kasa & Ödemeler like the POS.
      case 'open-accounts':
        final accounts=widget.controller.accounts;
        final named={for(final a in accounts)for(final o in a.orders)o['id']};
        final open=entries('openAccounts');
        final due=open.fold<int>(0,(n,o)=>n+boardDue(o));
        return [
        NohutMetric(key:const ValueKey('accounts-due'),label:'Ödenmemiş',value:money(due),icon:Icons.pending_actions_outlined,
          caption:'${open.length} açık hesap',emphasis:true),
        const SizedBox(height:10),
        NohutMetricGrid(minTileWidth:150,children:[
          NohutMetric(label:'Açık masa',value:'${open.where((o)=>o['source']=='Masa').length}',icon:Icons.table_restaurant_outlined,
            caption:money(open.where((o)=>o['source']=='Masa').fold<int>(0,(n,o)=>n+boardDue(o)))),
          NohutMetric(label:'Açık Gel-Al',value:'${open.where((o)=>o['source']!='Masa').length}',icon:Icons.shopping_bag_outlined,
            caption:money(open.where((o)=>o['source']!='Masa').fold<int>(0,(n,o)=>n+boardDue(o)))),
        ]),
        // Owner 2026-12-22: people with their name, and one slip for all.
        title('Kişiler'),
        if(accounts.isEmpty)notice('İsimli açık hesap yok. Gel-Al siparişine isim yazınca burada görünür.'),
        for(final a in accounts)OpenAccountRow(account:a,onTap:()=>showAccount(a)),
        if(data!=null)OpenOrderLists(orders:[for(final o in open)if(!named.contains(o['id']))o],now:DateTime.now(),
          onTap:(_){if(widget.controller.online)openPos();}),
        if(data==null)notice('Açık hesaplar yükleniyor…'),
      ];
      case 'payments':
        final cash=data?['cashCents'] is int?data!['cashCents'] as int:null;
        final card=data?['cardCents'] is int?data!['cardCents'] as int:null;
        final open=entries('openAccounts');
        final due=open.fold<int>(0,(n,o)=>n+boardDue(o));
        final sum=(cash??0)+(card??0);
        return [
        NohutMetric(key:const ValueKey('kasa-total'),label:'Toplam tahsilat',emphasis:true,icon:Icons.account_balance_wallet_outlined,
          value:cash==null&&card==null?'—':money(sum),caption:'${day==ReportPeriod.day(ReportPeriod.today())?'Bugün':dayLabel(day)} · iade düşülmüş'),
        const SizedBox(height:10),
        NohutMetricGrid(minTileWidth:150,children:[
          NohutMetric(label:'Nakit',value:amount(cash),icon:Icons.payments_outlined,
            caption:sum==0?null:'%${((cash??0)*100/sum).round()}'),
          NohutMetric(label:'Kart',value:amount(card),icon:Icons.credit_card,
            caption:sum==0?null:'%${((card??0)*100/sum).round()}'),
        ]),
        const SizedBox(height:10),
        NohutMetric(label:'Tahsil edilecek',value:money(due),icon:Icons.pending_actions_outlined,caption:'${open.length} açık hesap'),
        if(sum>0)...[
          const SizedBox(height:12),
          Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            const Text('Tahsilat Dağılımı',style:TextStyle(fontWeight:FontWeight.w800,fontSize:15.5)),
            const SizedBox(height:10),
            ClipRRect(borderRadius:BorderRadius.circular(6),child:SizedBox(height:12,child:Row(children:[
              if((cash??0)>0)Expanded(flex:cash!,child:Container(color:NohutStyle.green)),
              if((card??0)>0)Expanded(flex:card!,child:Container(color:NohutStyle.gold)),
            ]))),
            const SizedBox(height:8),
            Wrap(spacing:14,children:[
              for(final (c,l) in [(NohutStyle.green,'Nakit'),(NohutStyle.gold,'Kart')])
                Row(mainAxisSize:MainAxisSize.min,children:[
                  Container(width:9,height:9,decoration:BoxDecoration(color:c,shape:BoxShape.circle)),
                  const SizedBox(width:5),Text(l,style:const TextStyle(fontSize:12.5)),
                ]),
            ]),
          ]))),
        ],
        if(open.isNotEmpty)OpenOrderLists(orders:open,now:DateTime.now(),
          onTap:(_){if(widget.controller.online)go('tables');}),
        notice('Kasa açılış / kapanış, iade ve banka terminali Nohut POS’ta yapılır.'),
      ];
      case 'reports':return [
        DeskActions([
        FilledButton.icon(onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(
          builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Raporlar · PDF')),body:ManagerFinancePage(store:finance)))),
          icon:const Icon(Icons.picture_as_pdf),label:const Text('Tam Yönetim Raporu · Tek PDF')),
        OutlinedButton.icon(key:const ValueKey('reports-sales'),
          onPressed:offline?null:()=>Navigator.of(context).push(MaterialPageRoute<void>(
            builder:(_)=>SalesPage(request:api.request))),
          icon:const Icon(Icons.bar_chart_outlined),label:const Text('Satış Analizi · En Çok Satanlar')),
        OutlinedButton.icon(key:const ValueKey('reports-demand'),
          onPressed:offline?null:()=>Navigator.of(context).push(MaterialPageRoute<void>(
            builder:(_)=>DemandPage(request:api.request))),
          icon:const Icon(Icons.grid_on_outlined),label:const Text('Yoğunluk · Gün ve Saat')),
        ]),
        ...stats(),
      ];
      case 'finance':return [
        DeskActions([
        FilledButton.icon(key:const ValueKey('owner-payroll'),onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(
          builder:(_)=>OwnerPayrollPage(request:api.request,ibanOf:ibanOf,link:api.cloud))),
          icon:const Icon(Icons.payments_outlined),label:const Text('Haftalık Maaş Ödemeleri')),
        OutlinedButton.icon(onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(
          builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Finans')),body:ManagerFinancePage(store:finance)))),
          icon:const Icon(Icons.account_balance_wallet),label:const Text('Finans · Giderler · Aylık Rapor')),
        OutlinedButton.icon(onPressed:()=>Navigator.of(context).push(MaterialPageRoute<void>(
          builder:(_)=>Scaffold(appBar:AppBar(title:const Text('Hızlı Günlük Gider')),body:ExpenseDraftPage(store:finance,ownerMode:true)))),
          icon:const Icon(Icons.add),label:const Text('Hızlı Günlük Gider')),
        ]),
        // A computer has room for the month itself, not only for its button.
        if(isDesk(context))...[const SizedBox(height:12),
          SizedBox(height:(MediaQuery.sizeOf(context).height-190).clamp(420,1200),child:ManagerFinancePage(store:finance))],
      ];
      case 'market-prices':return marketContent();
      case 'settings':
        final nc=context.nohut;
        Widget tile(IconData icon,String title,String subtitle,{Widget? trailing})=>ListTile(
          leading:Icon(icon,color:nc.muted),title:Text(title,style:const TextStyle(fontWeight:FontWeight.w600)),
          subtitle:Text(subtitle),trailing:trailing);
        final canApprove = api.cloud?.info?.isOwner == true || (api.cloud?.info?.grants.contains('staff.manage') ?? false);
        final synced=noticeFeed?.syncedAt;
        return [
        // Owner 2026-12-22: only what can be changed on this phone, plus how
        // fresh the POS data is. Lists of what Windows owns are gone.
        DeskSplit(left:[
        if(api.cloudMode && api.cloud!=null && canApprove)
          Card(child:ListTile(key:const ValueKey('settings-requests'),
            leading:Icon(Icons.how_to_reg_outlined,color:nc.heading),
            title:const Text('Talepler',style:TextStyle(fontWeight:FontWeight.w700)),
            subtitle:const Text('Yeni cihaz onayı · haftalık mesai gönderimleri'),
            trailing:const Icon(Icons.chevron_right),
            onTap:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>RequestsPage(
              link:api.cloud!,
              payroll:(w)=>api.request({'operation':'ownerPayroll',if(w!=null)'weekStart':w})))))),
        title('Hesabım'),
        if(api.cloudMode)AccountCard(link:api.cloud!,name:whoName,onChanged:(){if(mounted)setState((){});widget.controller.refresh();})
        else Card(child:tile(Icons.verified_user_outlined,whoName,'Yetkili yönetici · kimlik Windows eşleştirmesinden gelir')),
        if(api.cloudMode)AlertSettings(link:api.cloud),
        ],right:[
        title('Görünüm'),
        const LanguageCard(),
        const Card(child:ThemePicker()),
        if(api.cloudMode)const AppUpdateSettings(),
        title('Bağlantı'),
        Card(child:Column(children:[
          if(api.cloudMode)...[
            tile(offline?Icons.cloud_off_outlined:Icons.cloud_done_outlined,onComputer?'Bu bilgisayar':'Bu telefon',
              offline?'İnternet yok · son kopya gösteriliyor':'İnternet olan her yerden çalışır',
              trailing:NohutPill(offline?'Bağlantı yok':'Bağlı',tone:offline?NohutTone.warning:NohutTone.success)),
            const Divider(height:1),
            ListTile(key:const ValueKey('settings-pos-sync'),leading:Icon(Icons.point_of_sale_outlined,color:nc.muted),
              title:const Text('Nohut POS',style:TextStyle(fontWeight:FontWeight.w600)),
              subtitle:Text(synced==null?'Son bilgi zamanı okunamadı':'Son bilgi: ${agoLabel(synced)}'),
              trailing:const Icon(Icons.refresh),
              onTap:()async{await widget.controller.refresh();await refresh();await loadNotifications();
                await finance.sync(force:true);if(mounted)setState((){});}),
          ] else ...[
            tile(offline?Icons.cloud_off_outlined:Icons.lan_outlined,offline?'Çevrimdışı kopya':'Windows bağlı',api.host??'—',
              trailing:NohutPill(offline?'Bağlantı yok':'Bağlı',tone:offline?NohutTone.warning:NohutTone.success)),
            const Divider(height:1),
            ListTile(key:const ValueKey('settings-finance-sync'),leading:Icon(Icons.sync,color:nc.muted),
              title:const Text('Finansı Yenile'),
              subtitle:Text(finance.lastSync==null?'Henüz eşitlenmedi':'Son eşitleme ${TimeOfDay.fromDateTime(finance.lastSync!).format(context)}'),
              onTap:()async{await finance.sync(force:true);if(mounted)setState((){});}),
          ],
        ])),
        if(api.cloudMode)Padding(padding:const EdgeInsets.only(top:12),child:Card(child:ListTile(
          key:const ValueKey('settings-logout'),leading:Icon(Icons.logout,color:nc.danger),
          title:Text('Çıkış Yap',style:TextStyle(color:nc.danger,fontWeight:FontWeight.w700)),
          onTap:confirmLogout))),
        ]),
        if(!api.cloudMode)title('Bu cihaz'),
        if(!api.cloudMode)Card(child:ListTile(key:const ValueKey('settings-forget'),
          leading:Icon(Icons.phonelink_erase_outlined,color:nc.danger),
          title:Text('Yönetim Bağlantısını Unut',style:TextStyle(color:nc.danger,fontWeight:FontWeight.w600)),
          subtitle:const Text('Yerel onaylı kopyalar silinir. Bekleyen finans işlemleri korunur.'),
          onTap:()async{
          final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
            title:const Text('Yönetim bağlantısı kaldırılsın mı?'),
            content:const Text('Yerel onaylı kopyalar silinir. Bekleyen finans işlemleri korunur.'),
            actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Vazgeç')),
              FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Bağlantıyı kaldır'))]));
          if(yes==true&&mounted){await api.forget();widget.onUnpair();}
        })),
      ];
      default:return [];
    }
  }
  @override
  Widget build(BuildContext context){
    final desk=isDesk(context);
    final wide=desk||MediaQuery.sizeOf(context).width>=900;
    final barIndex=_bar.indexWhere((b)=>b.$1==section);
    final actions=<Widget>[if(api.cloudMode)IconButton(tooltip:'Bildirimler',onPressed:(){setState(()=>section='notifications');unawaited(loadNotifications());},icon:Badge(label:Text('${noticeFeed?.unreadCount??0}'),isLabelVisible:(noticeFeed?.unreadCount??0)>0,child:const Icon(Icons.notifications_outlined))),
          IconButton(tooltip:'Yenile',onPressed:loading?null:()async{
          await widget.controller.refresh();await refresh();await loadNotifications();
        },icon:const Icon(Icons.refresh)),
          if(api.cloudMode)PopupMenuButton<String>(key:const ValueKey('owner-account-menu'),tooltip:tr('Hesabım'),
            onSelected:(v){if(v=='logout')confirmLogout();if(v=='settings')go('settings');},
            itemBuilder:(_)=>[
              PopupMenuItem(enabled:false,child:Text(whoName,style:const TextStyle(fontWeight:FontWeight.w800))),
              const PopupMenuItem(value:'settings',child:ListTile(leading:Icon(Icons.settings_outlined),title:Text('Ayarlar'),contentPadding:EdgeInsets.zero)),
              const PopupMenuItem(value:'logout',key:ValueKey('owner-menu-logout'),child:ListTile(leading:Icon(Icons.logout),title:Text('Çıkış Yap'),contentPadding:EdgeInsets.zero)),
            ],
            child:Padding(padding:const EdgeInsets.symmetric(horizontal:6),child:MyPhoto(link:api.cloud,name:whoName))),
    ];
    final info=<Widget>[
              ActionChip(avatar:const Icon(Icons.calendar_today,size:17),onPressed:loading?null:pickDay,
                label:Text(day==ReportPeriod.day(ReportPeriod.today())?'Bugün':dayLabel(day))),
              NohutPill(offline?'Çevrimdışı kopya':(api.cloudMode?'Bulut bağlı':'Windows bağlı'),
                tone:offline?NohutTone.warning:NohutTone.success,
                icon:offline?Icons.cloud_off_outlined:(api.cloudMode?Icons.cloud_done_outlined:Icons.lan_outlined)),
              if(live!=null)NohutPill(live!.label(),key:const ValueKey('live-status'),
                tone:live!.status==LiveStatus.retrying?NohutTone.warning:NohutTone.success,
                icon:live!.status==LiveStatus.retrying?Icons.sync_problem_outlined:Icons.sync),
    ];
    return Scaffold(
      key:scaffoldKey,
      appBar:desk?null:AppBar(title:Text(section=='notifications'?'Bildirimler':sectionLabel(section)),
        actionsPadding:const EdgeInsetsDirectional.only(end:6),
        actions:actions),
      drawer:wide?null:Drawer(child:menu(true)),
      body:Row(children:[
        if(desk)deskMenu()else if(wide)SizedBox(width:244,child:menu(false)),
        Expanded(child:Column(children:[
          if(desk)DeskHead(title:section=='notifications'?'Bildirimler':sectionLabel(section),
            info:section=='settings'||section=='notifications'?const []:info,actions:actions),
          Expanded(child:Align(alignment:Alignment.topCenter,child:ConstrainedBox(constraints:BoxConstraints(maxWidth:desk?deskPage:1100),
          child:ListView(key:desk?ValueKey('desk-$section'):null,padding:desk?const EdgeInsets.fromLTRB(24,14,24,28):const EdgeInsets.fromLTRB(16,8,16,24),children:[
            if(!desk&&section!='settings' && section!='notifications')Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:info),
            const SizedBox(height:8),
            if(loading)const Padding(padding:EdgeInsets.only(bottom:8),child:LinearProgressIndicator()),
            if(error!=null)notice(error!),
            ...body(),
          ])))),
        ])),
      ]),
      bottomNavigationBar:wide?null:MediaQuery.withClampedTextScaling(maxScaleFactor:1.15,child:NavigationBar(
        selectedIndex:barIndex<0?_bar.length:barIndex,
        onDestinationSelected:(i){
          if(i==_bar.length){scaffoldKey.currentState?.openDrawer();return;}
          go(_bar[i].$1);
        },
        destinations:[
          for(final (_,label,icon) in _bar)NavigationDestination(icon:Icon(icon),label:label),
          const NavigationDestination(icon:Icon(Icons.more_horiz),label:'Daha Fazla'),
        ])),
    );
  }
}

