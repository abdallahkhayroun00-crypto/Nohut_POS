/// Personel › Hesaplar & Yetkiler (spec §23.3, task A3/A4).
///
/// Runs only on the Windows POS, which is the authority for local accounts.
/// Every change goes through [LocalAuth] (validated, audited); no password,
/// PIN or token is ever shown again after it is entered.
library;

import 'dart:math';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'brand.dart';
import 'cloud_account_link_plan.dart';
import 'local_accounts.dart';
import 'permission_catalogue.g.dart';
import 'staff_stats.dart';
import 'pos_logic.dart';
import 'staff_cloud_invite_dialog.dart';
import 'staff_cloud_invite_inspection.dart';
import 'staff_cloud_invite_renewal.dart';

const _sectionNames = {
  'menu': 'Menü', 'sync': 'Bulut & Senkronizasyon', 'backup': 'Yedekleme',
  'permissions': 'Yetkiler', 'tables': 'Masalar', 'orders': 'Siparişler',
  'pickup': 'Gel-Al', 'payments': 'Ödemeler', 'receipts': 'Fişler',
  'online': 'Online siparişler', 'platform': 'Platform Yönetimi', 'shifts': 'Vardiyalar', 'payroll': 'Bordro',
  'dashboard': 'Genel bakış', 'sales': 'Satışlar', 'finance': 'Finans',
  'reports': 'Raporlar', 'staff': 'Personel', 'accounts': 'Cari hesaplar',
  'integrations': 'Entegrasyonlar', 'reviews': 'Yorumlar', 'audit': 'Denetim',
  'users': 'Kullanıcılar',
};

/// Plain Turkish names for the grant editor; the id stays as a small caption
/// so support can match it to the contract. A missing entry shows the id.
const operationNames = {
  'menu.view': 'Menüyü görme', 'menu.product.edit': 'Ürün düzenleme',
  'menu.price.edit': 'Fiyat değiştirme', 'menu.category.edit': 'Kategori düzenleme',
  'menu.campaign.edit': 'Kampanya düzenleme', 'menu.stock.toggle': 'Stok aç/kapat',
  'menu.qr.publish': 'QR menüyü yayınlama',
  'sync.view': 'Senkronizasyon durumunu görme', 'sync.manual': 'Elle senkronizasyon',
  'sync.retry': 'Başarısız senkronizasyonu yeniden deneme', 'sync.auto.configure': 'Otomatik senkronizasyon ayarı',
  'backup.view': 'Yedekleri görme', 'backup.manual': 'Elle yedek alma',
  'backup.auto.configure': 'Otomatik yedek ayarı', 'backup.verify': 'Yedeği doğrulama',
  'tables.view': 'Masaları görme', 'orders.create': 'Sipariş alma', 'orders.edit': 'Siparişi düzeltme',
  'orders.move': 'Masa taşıma', 'orders.release': 'Masayı boşaltma',
  'pickup.contact.view': 'Gel-Al müşteri iletişimini görme',
  'payments.take': 'Ödeme alma', 'payments.correct': 'Ödeme düzeltme', 'payments.refund': 'İade',
  'receipts.print': 'Fiş yazdırma', 'online.view': 'Online siparişleri görme',
  'online.act': 'Online siparişi işleme',
  'platform.view': 'Platform durumunu görme', 'platform.store.toggle': 'Restoranı platformda açma/kapatma',
  'platform.schedule.edit': 'Platform çalışma saatlerini değiştirme', 'platform.catalog.toggle': 'Platformda ürün/kategori açma/kapatma', 'shifts.self': 'Kendi mesai ve vardiyası',
  'payroll.self.view': 'Kendi ücretini görme', 'dashboard.view': 'Genel bakış',
  'sales.view': 'Satış tutarlarını görme', 'finance.view': 'Finansı görme',
  'finance.edit': 'Finans düzenleme', 'expenses.quick_add': 'Hızlı gider ekleme',
  'reports.view': 'Raporları görme', 'reports.export': 'Rapor dışa aktarma',
  'staff.view': 'Personeli ve ekip performansını görme', 'staff.manage': 'Personel düzenleme',
  'shifts.manage': 'Vardiya planlama', 'payroll.view': 'Maaşları görme',
  'payroll.manage': 'Maaş ödemesi işleme', 'accounts.view': 'Cari hesapları görme',
  'accounts.settle': 'Cari hesap kapatma', 'integrations.view': 'Entegrasyonları görme',
  'reviews.reply': 'Yorum yanıtlama', 'reviews.view': 'Geri bildirimleri görme', 'google.view': 'Google İşletme Profilini görme', 'audit.view': 'Denetim kaydını görme',
};

class AccountsPanel extends StatefulWidget {
  const AccountsPanel({super.key, required this.auth, required this.employees,
    this.employeeId, this.yoneticiUrl, this.staffCloudInviteIssuer, this.staffCloudInviteInspector, this.staffCloudInviteRenewal});
  final StaffCloudInviteRenewal? staffCloudInviteRenewal;
  final StaffCloudInviteInspector? staffCloudInviteInspector;
  /// Unset in production until the reviewed server contract and recovery gates
  /// are verified. Never substitute local PIN/account reset for cloud issuance.
  final StaffCloudInviteIssuer? staffCloudInviteIssuer;
  final LocalAuth auth;
  final List<Json> employees;
  /// Only this person's sign-in and phones (Personel › a person).
  final int? employeeId;
  /// Address of the local Yönetici browser app, shown to the owner.
  final String? yoneticiUrl;
  @override
  State<AccountsPanel> createState() => _AccountsPanelState();
}

class _AccountsPanelState extends State<AccountsPanel> {
  static const actor = 'windows';
  LocalAuth get auth => widget.auth;

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    try {
      await action();
      _toast(done);
    } on LocalAuthException catch (e) {
      _toast(e.message.isNotEmpty ? e.message : 'İşlem yapılamadı (${e.code}).');
    } catch (e) {
      // Never fail silently: the owner pressed a button and must see a result.
      _toast('İşlem yapılamadı: $e');
    }
    if (mounted) setState(() {});
  }

  String _employeeName(Object? id) {
    for (final e in widget.employees) {
      if (e['id'] == id) return '${e['name']}';
    }
    return '';
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Onayla')),
          ],
        ),
      ) ??
      false;

  // ------------------------------------------------------------ dialogs
  List<Json> _unlinkedEmployees() {
    final linked = {for (final u in auth.users()) if (u['employeeId'] != null) u['employeeId']};
    final counts = <int, int>{};
    for (final e in widget.employees) {
      final id = e['id'];
      if (id is int) counts[id] = (counts[id] ?? 0) + 1;
    }
    return [for (final e in widget.employees)
      if (e['active'] == true && e['id'] is int && (e['id'] as int) > 0 &&
          counts[e['id']] == 1 && !linked.contains(e['id'])) e];
  }

  Future<void> _linkExistingUser(Json user) async {
    final candidates = _unlinkedEmployees();
    if (candidates.isEmpty) {
      _toast('Bağlanabilecek personel yok.');
      return;
    }
    int? selected;
    final ok = await showDialog<bool>(context: context, builder: (c) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Mevcut kullanıcıyı personele bağla'),
        content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Kullanıcı: ${user['username']}'),
          DropdownButtonFormField<int>(
            key: const ValueKey('employee-link-select'),
            initialValue: selected,
            decoration: const InputDecoration(labelText: 'Personel'),
            items: [for (final e in candidates)
              DropdownMenuItem(value: e['id'] as int, child: Text('${e['name']}'))],
            onChanged: (value) => update(() => selected = value)),
          const Text('Personel geçmişi, maaşları ve kullanıcı yetkileri korunur. Güvenlik için açık oturumlar kapatılır.'),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: selected == null ? null : () => Navigator.pop(c, true),
            child: const Text('Bağla')),
        ],
      ),
    ));
    if (ok != true || selected == null || !mounted) return;
    await _run(() async => auth.linkEmployee(user['userId'] as String, selected!, actor: actor),
        'Personel ve kullanıcı hesabı bağlandı.');
  }

  Future<void> _userDialog({bool owner = false}) async {
    final name = TextEditingController(), pass = TextEditingController(), pass2 = TextEditingController();
    String role = owner ? 'Yönetici' : 'Personel';
    int? employee;
    String? error;
    // Staff normally get a one-time code and choose their own password.
    var withCode = !owner;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
        title: Text(owner ? 'İşletme sahibi hesabı' : 'Kullanıcı ekle'),
        content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Kullanıcı adı')),
          if (!owner) SwitchListTile(
            key: const ValueKey('user-with-code'),
            contentPadding: EdgeInsets.zero,
            value: withCode,
            onChanged: (v) => set(() => withCode = v),
            title: const Text('Aktivasyon koduyla'),
            subtitle: const Text('Kişi telefonunda kodu girip kendi PIN’ini belirler (şifre yok).')),
          if (!withCode) ...[
            TextField(controller: pass, obscureText: true,
                decoration: const InputDecoration(labelText: 'PIN (5 rakam)')),
            TextField(controller: pass2, obscureText: true,
                decoration: const InputDecoration(labelText: 'PIN (tekrar)')),
          ],
          if (!owner) DropdownButtonFormField<String>(
            initialValue: role,
            decoration: const InputDecoration(labelText: 'Rol (varsayılan yetkiler)'),
            items: [for (final r in localAuthRoles) DropdownMenuItem(value: r, child: Text(r))],
            onChanged: (v) => set(() => role = v ?? role),
          ),
          DropdownButtonFormField<int?>(
            initialValue: employee,
            decoration: const InputDecoration(labelText: 'Bağlı çalışan (siparişlerde görünen ad)'),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('Bağlı değil')),
              for (final e in _unlinkedEmployees())
                DropdownMenuItem<int?>(value: e['id'] as int?, child: Text('${e['name']}')),
            ],
            onChanged: (v) => set(() => employee = v),
          ),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(error!, style: const TextStyle(color: Colors.red))),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () {
            if (!withCode && pass.text != pass2.text) return set(() => error = 'PIN’ler aynı değil.');
            Navigator.pop(c, true);
          }, child: const Text('Oluştur')),
        ],
      )),
    );
    if (ok != true) return;
    if (!withCode) {
      await _run(() => auth.createUser(username: name.text, password: pass.text, role: role,
          employeeId: employee, isOwner: owner, actor: actor), 'Hesap oluşturuldu.');
      return;
    }
    String? userId;
    await _run(() async {
      // A random password nobody knows until the code is used.
      final rnd = Random.secure();
      final placeholder = List.generate(32, (_) => rnd.nextInt(36).toRadixString(36)).join();
      userId = await auth.createUser(username: name.text, password: placeholder, role: role,
          employeeId: employee, actor: actor);
    }, 'Hesap oluşturuldu.');
    if (userId != null) await _issueActivation(userId!, name.text.trim(), confirm: false);
  }

  /// Staff already in Personel keep their linked history: one account per
  /// person, linked by employee id, each with a one-time activation code.
  Future<void> _fromEmployees() async {
    final pending = _unlinkedEmployees();
    if (pending.isEmpty) {
      _toast('Hesabı olmayan personel yok.');
      return;
    }
    final taken = <String>{};
    final names = <int, TextEditingController>{};
    for (final e in pending) {
      final n = auth.suggestUsername('${e['name']}', taken);
      taken.add(n);
      names[e['id'] as int] = TextEditingController(text: n);
    }
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Personelden hesap oluştur'),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Her personel kayıtlı verisiyle (mesai, maaş, siparişler) bağlı kalır. '
          'Kullanıcı adlarını değiştirebilirsiniz. Herkese tek kullanımlık aktivasyon kodu verilir; '
          'kişi kodla kendi PIN’ini belirler.'),
        const SizedBox(height: 10),
        for (final e in pending)
          Padding(padding: const EdgeInsets.only(top: 8), child: TextField(
            key: ValueKey('from-employee-${e['id']}'),
            controller: names[e['id'] as int],
            decoration: InputDecoration(labelText: '${e['name']} · kullanıcı adı'))),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
        FilledButton(key: const ValueKey('from-employees-create'),
          onPressed: () => Navigator.pop(c, true), child: Text('${pending.length} hesap oluştur')),
      ],
    ));
    if (ok != true) return;
    final done = <(String, String)>[];
    final failed = <String>[];
    final rnd = Random.secure();
    for (final e in pending) {
      final username = names[e['id'] as int]!.text.trim();
      try {
        final placeholder = List.generate(32, (_) => rnd.nextInt(36).toRadixString(36)).join();
        final id = await auth.createUser(username: username, password: placeholder,
            role: 'Personel', employeeId: e['id'] as int, actor: actor);
        final i = await auth.issueActivation(id, actor: actor);
        done.add((username, i.code));
      } on LocalAuthException catch (err) {
        failed.add('${e['name']}: ${err.message.isNotEmpty ? err.message : err.code}');
      }
    }
    for (final t in names.values) {
      t.dispose();
    }
    if (mounted) setState(() {});
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (c) => AlertDialog(
      title: const Text('Aktivasyon kodları'),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (u, code) in done)
          Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
            Expanded(child: Text(u, style: const TextStyle(fontWeight: FontWeight.w700))),
            SelectableText(code, key: ValueKey('code-$u'), style: const TextStyle(
              fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 3, color: NohutBrand.green)),
          ])),
        for (final f in failed) Text(f, style: const TextStyle(color: Colors.red)),
        const SizedBox(height: 10),
        const Text('Kodlar 72 saat geçerli ve tek kullanımlıktır. Bu pencere kapanınca bir daha gösterilmez; '
          'gerekirse kişinin menüsünden yenisini oluşturun.'),
      ]))),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Tamam'))],
    ));
  }

  Future<void> _issueActivation(String userId, String username, {bool confirm = true}) async {
    if (confirm && !await _confirm('Aktivasyon kodu oluştur',
        '$username için yeni bir tek seferlik kod oluşturulsun mu? Mevcut PIN’i ve açık oturumları geçersiz olur; '
        'kişi telefonunda kodu girip yeni PIN’ini belirler.')) {
      return;
    }
    ({String code, DateTime expiresAt})? issued;
    await _run(() async => issued = await auth.issueActivation(userId, actor: actor), 'Aktivasyon kodu hazır.');
    final i = issued;
    if (i == null || !mounted) return;
    final until = i.expiresAt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    await showDialog<void>(context: context, builder: (c) => AlertDialog(
      title: const Text('Aktivasyon kodu'),
      content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Kullanıcı adı: $username', style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        Center(child: SelectableText(i.code, key: const ValueKey('activation-code'),
          style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 4,
            color: NohutBrand.green))),
        const SizedBox(height: 12),
        Text('Son kullanım: ${two(until.day)}.${two(until.month)}.${until.year} ${two(until.hour)}:${two(until.minute)} · tek kullanımlık',
          style: const TextStyle(color: NohutBrand.muted)),
        const SizedBox(height: 8),
        const Text('Kişi Nohut Personel uygulamasında “Aktivasyon kodum var”a dokunup kullanıcı adını ve bu kodu girer. '
          'Kod bu pencere kapanınca bir daha gösterilmez; gerekirse yenisini oluşturun.'),
      ])),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Tamam'))],
    ));
  }

  /// Read-only until the owner is bound to the cloud and an authenticated
  /// Windows invite channel is available. Does not reset local activation.
  Future<void> _cloudLinkPreview(Json user) async {
    var alias = '${user['username']}';
    String? error;
    CloudAccountLinkPlan? plan;
    final issuer = widget.staffCloudInviteIssuer;
    final inspector = widget.staffCloudInviteInspector;
    final renewal = widget.staffCloudInviteRenewal;
    final approved = await showDialog<({CloudAccountLinkPlan plan,String action})>(context: context, builder: (c) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Bulut hesabını eşleştir — ön kontrol'),
        content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Mevcut hesap: ${user['username']}'),
            Text('Personel: ${_employeeName(user['employeeId'])} · ID: ${user['employeeId']}'),
            const SizedBox(height: 12),
            TextFormField(initialValue: alias, autocorrect: false,
              decoration: const InputDecoration(labelText: 'Bulut kullanıcı adı'),
              onChanged: (value) => update(() { alias = value; plan = null; error = null; })),
            const SizedBox(height: 10),
            const Text('Kişisel e-posta gerekli değil. Yerel PIN, bağlı cihazlar ve geçmiş kayıtlar değişmez.'),
            if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (plan != null) ...[
              const SizedBox(height: 12),
              Text('Bulut kullanıcı adı: ${plan!.cloudUsername}'),
              Text('Personel ID: ${plan!.employeeId} · Rol: ${plan!.role}'),
              Text('${plan!.grants.length} mevcut yetki korunacak.'),
              const Text('Ön kontrol başarılı. Bulut daveti henüz oluşturulmadı; '
                  'sahip doğrulaması ve güvenli bağlantı tamamlanmalı.'),
              if (issuer == null)
                const Text('Bulut aktivasyonu henüz kullanıma hazır değil.'),
            ],
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Kapat')),
          FilledButton(onPressed: () {
            update(() {
              try {
                plan = CloudAccountLinkPlan.prepare(user: user, users: auth.users(),
                    employees: widget.employees, explicitAlias: alias);
                error = null;
              } on CloudAccountLinkException catch (e) {
                plan = null;
                error = switch (e.code) {
                  'invalid_cloud_alias' => '3–32 ASCII karakterli benzersiz kullanıcı adı girin.',
                  'alias_collision' => 'Bu kullanıcı adı başka bir hesaba ait.',
                  'ambiguous_employee' || 'invalid_local_link' => 'Mevcut personel bağlantısı doğrulanamadı.',
                  'stale_or_inactive_link' => 'Personel veya yetkiler değişti. Pencereyi kapatıp tekrar açın.',
                  'unknown_grants' || 'owner_only_grant' => 'Mevcut yetkiler güvenli biçimde eşleştirilemedi.',
                  _ => 'Bu hesap bulut eşleştirmesine uygun değil.',
                };
              }
            });
          }, child: const Text('Ön kontrol')),
          if (plan != null && inspector != null)
            TextButton(key: const ValueKey('cloud-invite-inspect'),
              onPressed: () => Navigator.pop(c, (plan:plan!,action:'inspect')),
              child: const Text('Davet Durumunu Kontrol Et')),
          if (plan != null && renewal != null)
            TextButton(key:const ValueKey('cloud-invite-renew'),
              onPressed:()=>Navigator.pop(c,(plan:plan!,action:'renew')),
              child:const Text('Aktivasyon Kodunu Yenile')),
          if (plan != null && issuer != null)
            FilledButton(key: const ValueKey('cloud-invite-continue'),
              onPressed: () => Navigator.pop(c, (plan:plan!,action:'issue')),
              child: const Text('Sahip doğrulamasına geç')),
        ],
      ),
    ));
    if (!mounted || approved == null) return;
    CloudAccountLinkPlan freshPlan() {
      if (!mounted || (switch(approved.action){
          'inspect'=>widget.staffCloudInviteInspector!=inspector,
          'renew'=>widget.staffCloudInviteRenewal!=renewal,
          _=>widget.staffCloudInviteIssuer!=issuer,
        })) {
        throw const CloudAccountLinkException('stale_or_inactive_link');
      }
      return CloudAccountLinkPlan.prepare(user:user,users:auth.users(),
        employees:widget.employees,explicitAlias:approved.plan.cloudUsername);
    }
    if(approved.action=='renew'){
      if(renewal==null||widget.staffCloudInviteRenewal!=renewal)return;
      await showStaffCloudInviteRenewal(context,plan:approved.plan,
        revalidate:freshPlan,renewal:renewal);
    }else if (approved.action=='inspect') {
      if (inspector == null || widget.staffCloudInviteInspector != inspector) return;
      await showStaffCloudInviteInspection(context,plan:approved.plan,
        inspect:inspector,revalidate:freshPlan);
    } else {
      if (issuer == null || widget.staffCloudInviteIssuer != issuer) return;
      await showStaffCloudInviteDialog(context,plan:approved.plan,
        issue:issuer,revalidate:freshPlan);
    }
  }

  Future<void> _passwordDialog(Json user) async {
    final pass = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text('${user['username']} · PIN belirle'),
      content: TextField(controller: pass, obscureText: true,
          decoration: const InputDecoration(labelText: 'Yeni PIN (5 rakam)')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Kaydet')),
      ],
    ));
    if (ok != true) return;
    await _run(() async {
      await auth.resetPassword(user['userId'] as String, pass.text, actor: actor);
      auth.revokeSessions(user['userId'] as String, actor: actor);
    }, 'PIN değişti; açık oturumlar kapatıldı.');
  }

  Future<void> _grantsDialog(Json user) async {
    final userId = user['userId'] as String;
    final grants = (user['grants'] as List).cast<String>().toSet();
    final bySection = <String, List<String>>{};
    for (final e in permissionCatalogue.entries) {
      if (e.value.sensitivity == 'ownerOnly') continue;
      (bySection[e.value.section] ??= []).add(e.key);
    }
    await showDialog<void>(context: context, builder: (c) => StatefulBuilder(builder: (c, set) => AlertDialog(
      title: Text('${user['username']} · yetkiler'),
      content: SizedBox(width: 520, height: 520, child: ListView(children: [
        const Text('Yalnızca sahibe ait işlemler (geri yükleme, bulut kurulumu, yetki yönetimi) burada verilemez. '
            'Bulut & Senkronizasyon ve Yedekleme yalnızca Windows POS’ta çalışır.',
            style: TextStyle(fontSize: 12, color: NohutBrand.muted)),
        for (final s in bySection.entries) ...[
          Padding(padding: const EdgeInsets.only(top: 12, bottom: 2),
              child: Text(_sectionNames[s.key] ?? s.key,
                  style: const TextStyle(fontWeight: FontWeight.w800, color: NohutBrand.green))),
          for (final op in s.value)
            CheckboxListTile(
              dense: true,
              value: grants.contains(op),
              title: Text(operationNames[op] ?? op),
              subtitle: Text([
                op,
                if (permissionCatalogue[op]!.sensitivity == 'elevated') 'hassas',
                permissionCatalogue[op]!.clients.join(' · '),
              ].join(' · ')),
              onChanged: (v) {
                try {
                  auth.setGrant(userId, op, v == true, actor: actor);
                  set(() => v == true ? grants.add(op) : grants.remove(op));
                } on LocalAuthException catch (e) {
                  _toast(e.message.isNotEmpty ? e.message : e.code);
                }
              },
            ),
        ],
      ])),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Kapat'))],
    )));
    if (mounted) setState(() {});
  }

  Future<void> _mfaDialog(Json owner) async {
    final userId = owner['userId'] as String;
    final secret = auth.beginTotp(userId);
    final uri = 'otpauth://totp/Nohut%20POS:${Uri.encodeComponent('${owner['username']}')}'
        '?secret=$secret&issuer=Nohut%20POS&digits=6&period=30';
    final code = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: const Text('Sahip için iki adımlı doğrulama'),
      content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Google Authenticator, Microsoft Authenticator veya benzeri bir uygulamayla kodu okutun, '
            'sonra uygulamadaki 6 haneli kodu girin.'),
        const SizedBox(height: 10),
        SizedBox(width: 200, height: 200, child: QrImageView(data: uri, backgroundColor: Colors.white)),
        SelectableText(secret, style: const TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['Courier New', 'monospace'], fontSize: 12)),
        TextField(controller: code, keyboardType: TextInputType.number, maxLength: 6,
            decoration: const InputDecoration(labelText: 'Doğrulama kodu')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Etkinleştir')),
      ],
    ));
    if (ok != true) return;
    await _run(() async => auth.confirmTotp(userId, code.text.trim()), 'İki adımlı doğrulama açıldı.');
  }

  Future<void> _userAction(Json user, String action) async {
    final id = user['userId'] as String;
    switch (action) {
      case 'grants':
        return _grantsDialog(user);
      case 'password':
        return _passwordDialog(user);
      case 'pin':
        return _run(() async => auth.resetPin(id, actor: actor),
            'Restoran Wi-Fi (LAN) cihaz PIN’i sıfırlandı; sonraki kilitte kullanıcı adı ve PIN istenir. '
            'Bulut (Nohut uygulaması) girişi bundan etkilenmez: bulut hesapları “Yeni cihaz girişi” onayıyla yönetilir.');
      case 'sessions':
        return _run(() async => auth.revokeSessions(id, actor: actor), 'Tüm oturumlar kapatıldı.');
      case 'devices':
        if (!await _confirm('Cihazları kaldır', '${user['username']} için tüm güvenilen cihazlar ve oturumlar kaldırılsın mı? '
            'Bu cihazlarda tekrar giriş yapılamaz; yeni bir cihazdan giriş gerekir.')) return;
        return _run(() async => auth.revokeSessions(id, devicesToo: true, actor: actor), 'Cihazlar kaldırıldı.');
      case 'mfa':
        return _mfaDialog(user);
      case 'activation':
        return _issueActivation(id, '${user['username']}');
      case 'employee-link':
        return _linkExistingUser(user);
      case 'cloud-link':
        return _cloudLinkPreview(user);
      case 'toggle':
        final active = user['active'] == true;
        if (active && !await _confirm('Hesabı devre dışı bırak', '${user['username']} artık giriş yapamaz. Geçmiş kayıtları korunur.')) return;
        return _run(() async {
          auth.setActive(id, !active, actor: actor);
          if (active) auth.revokeSessions(id, actor: actor);
        }, active ? 'Hesap devre dışı.' : 'Hesap etkin.');
      default:
        if (action.startsWith('role:')) {
          return _run(() async => auth.setRole(id, action.substring(5), actor: actor), 'Rol güncellendi.');
        }
    }
  }

  // ------------------------------------------------------------ build
  Widget _card(String title, String subtitle, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13),
          side: const BorderSide(color: Color(0xffDCE8DE))),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(color: NohutBrand.green, fontSize: 15, fontWeight: FontWeight.w800)),
          Text(subtitle, style: const TextStyle(color: NohutBrand.muted, fontSize: 12)),
          const SizedBox(height: 8),
          ...children,
        ]),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final users = auth.users();
    final owner = users.where((u) => u['isOwner'] == true).firstOrNull;
    if (owner == null) {
      return _card('İşletme sahibi hesabı',
          'Bireysel girişleri başlatmak için önce işletme sahibi hesabını oluşturun. '
          'Personel paneli bu ayar açılana kadar bugünkü gibi çalışmaya devam eder.', [
        Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
          key: const ValueKey('create-owner'),
          onPressed: () => _userDialog(owner: true),
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: const Text('İşletme sahibi hesabı oluştur'),
        )),
      ]);
    }
    final idle = auth.idleLock.inMinutes;
    final one = widget.employeeId;
    final shown = one == null ? users : users.where((u) => u['employeeId'] == one).toList();
    final devices = one == null ? auth.devices()
        : [for (final u in shown) ...auth.devices(userId: u['userId'] as String)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (one == null) _card('Giriş kuralları', 'Personel ve Yönetici tarayıcı uygulamaları için.', [
        SwitchListTile(
          key: const ValueKey('lan-login-required'),
          contentPadding: EdgeInsets.zero,
          value: auth.lanLoginRequired,
          title: const Text('Bireysel giriş zorunlu'),
          subtitle: const Text('Açıkken telefonlar ad seçerek değil, kendi kullanıcı adı ve PIN’iyle girer. '
              'Çalışan hesabı oluşturulunca otomatik açık gelir; buradan kapatabilirsiniz.'),
          onChanged: (v) async {
            if (v && users.length < 2 &&
                !await _confirm('Yalnızca sahip hesabı var', 'Henüz çalışan hesabı yok. Açarsanız telefonlarda yalnızca sahip giriş yapabilir. Devam edilsin mi?')) {
              return;
            }
            auth.setSetting('lan_login_required', v ? '1' : '0', actor: actor);
            setState(() {});
          },
        ),
        SwitchListTile(
          key: const ValueKey('local-finance-http'),
          contentPadding: EdgeInsets.zero,
          value: auth.setting('local_finance_http') == '1',
          title: const Text('Yönetici uygulamasında finans verileri'),
          subtitle: Text('Kapalıyken /yonetici siparişleri ve menüyü gösterir; satış tutarları, aylık finans, '
              'bordro ve raporlar gizlenir. Yerel HTTPS bir iPhone’da doğrulanana kadar kapalı tutun.'
              '${widget.yoneticiUrl == null ? '' : '\nAdres: ${widget.yoneticiUrl}'}'),
          onChanged: (v) async {
            if (v && !await _confirm('Finans verilerini aç',
                'Restoran Wi-Fi ağı şifresiz HTTP kullanır. Aynı ağdaki biri trafiği izleyebilirse tutarları görebilir. '
                'Yalnızca çalışan ağı misafir ağından ayrıysa açın.')) {
              return;
            }
            auth.setSetting('local_finance_http', v ? '1' : '0', actor: actor);
            setState(() {});
          },
        ),
        Row(children: [
          const Expanded(child: Text('İşlem yapılmazsa kilitle')),
          DropdownButton<int>(
            value: const [5, 10, 15, 30, 60].contains(idle) ? idle : 30,
            items: [for (final m in const [5, 10, 15, 30, 60])
              DropdownMenuItem(value: m, child: Text('$m dakika'))],
            onChanged: (m) {
              if (m == null) return;
              auth.setSetting('idle_lock_minutes', '$m', actor: actor);
              auth.loadSettings();
              setState(() {});
            },
          ),
        ]),
      ]),
      _card(one == null ? 'Kullanıcılar' : 'Giriş hesabı',
          one == null ? 'Her kişi kendi hesabıyla girer; yetkiler kişiye göre ayarlanır.'
              : 'Kullanıcı adı, rol, yetkiler ve PIN; sağdaki menüden değiştirilir.', [
        if (shown.isEmpty) const Text('Henüz giriş hesabı yok.'),
        for (final u in shown)
          ListTile(
            key: ValueKey('user-${u['username']}'),
            contentPadding: EdgeInsets.zero,
            leading: _employeeName(u['employeeId']).isNotEmpty
                ? Opacity(opacity: u['active'] == true ? 1 : .45,
                    child: nohutAvatar({'id': u['employeeId'], 'name': _employeeName(u['employeeId'])}, size: 36))
                : Icon(u['isOwner'] == true ? Icons.verified_user_outlined : Icons.person_outline,
                    color: u['active'] == true ? NohutBrand.green : NohutBrand.muted),
            title: Text('${u['username']}${u['active'] == true ? '' : ' (devre dışı)'}'),
            subtitle: Text([
              u['isOwner'] == true ? 'İşletme sahibi' : '${u['role']}',
              if (_employeeName(u['employeeId']).isNotEmpty) _employeeName(u['employeeId']),
              if (u['employeeId'] == null) 'Personel bağlantısı yok',
              '${u['devices']} cihaz',
              if (u['isOwner'] == true) u['mfa'] == true ? 'iki adımlı doğrulama açık' : 'iki adımlı doğrulama kapalı',
              if (u['activation'] is Map)
                (u['activation'] as Map)['expired'] == true ? 'aktivasyon kodu geçersiz, yenisini oluşturun'
                    : 'aktivasyon bekliyor',
            ].join(' · ')),
            trailing: PopupMenuButton<String>(
              tooltip: 'İşlemler',
              onSelected: (a) => _userAction(u, a),
              itemBuilder: (c) => [
                if (u['isOwner'] != true) ...[
                  const PopupMenuItem(value: 'grants', child: Text('Yetkileri düzenle')),
                  for (final r in localAuthRoles)
                    if (r != u['role']) PopupMenuItem(value: 'role:$r', child: Text('Rol: $r')),
                ],
                if (u['active'] == true && u['employeeId'] == null)
                  const PopupMenuItem(value: 'employee-link', child: Text('Personel ile eşleştir')),
                if (u['isOwner'] != true && u['active'] == true)
                  const PopupMenuItem(value: 'activation', child: Text('Aktivasyon kodu oluştur')),
                if (u['isOwner'] != true && u['active'] == true)
                  const PopupMenuItem(value: 'cloud-link', child: Text('Bulut hesabını eşleştir — ön kontrol')),
                const PopupMenuItem(value: 'password', child: Text('PIN belirle (giriş)')),
                const PopupMenuItem(value: 'pin', child: Text('Cihaz PIN’ini sıfırla (yalnız restoran Wi-Fi)')),
                const PopupMenuItem(value: 'sessions', child: Text('Oturumları kapat')),
                const PopupMenuItem(value: 'devices', child: Text('Cihazları kaldır')),
                if (u['isOwner'] == true && u['mfa'] != true)
                  const PopupMenuItem(value: 'mfa', child: Text('İki adımlı doğrulamayı kur')),
                if (u['isOwner'] != true)
                  PopupMenuItem(value: 'toggle',
                      child: Text(u['active'] == true ? 'Devre dışı bırak' : 'Etkinleştir')),
              ],
            ),
          ),
        if (one == null || shown.isEmpty) Wrap(spacing: 10, runSpacing: 8, children: [
          OutlinedButton.icon(
            key: const ValueKey('add-user'),
            onPressed: _userDialog,
            icon: const Icon(Icons.person_add_alt_outlined),
            label: const Text('Kullanıcı ekle'),
          ),
          FilledButton.tonalIcon(
            key: const ValueKey('accounts-from-employees'),
            onPressed: _fromEmployees,
            icon: const Icon(Icons.groups_2_outlined),
            label: const Text('Personelden hesap oluştur'),
          ),
        ]),
      ]),
      _card('Güvenilen cihazlar', 'Bir telefon kaybolursa buradan kaldırın; oturumu hemen kapanır.', [
        if (devices.isEmpty) const Text('Henüz giriş yapılmış cihaz yok.'),
        for (final d in devices)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.smartphone_outlined),
            title: Text('${d['username']} · ${(d['label'] as String?)?.isNotEmpty == true ? d['label'] : d['client']}'),
            subtitle: Text(d['revoked'] == true ? 'Kaldırıldı'
                : 'Son görülme: ${d['lastSeenAt'] ?? '-'}${d['hasPin'] == true ? ' · PIN var' : ''}'),
            trailing: d['revoked'] == true ? null : TextButton(
              onPressed: () => _run(() async => auth.revokeDevice(d['deviceId'] as String, actor: actor),
                  'Cihaz kaldırıldı.'),
              child: const Text('Kaldır'),
            ),
          ),
      ]),
      if (one == null) _card('Son güvenlik olayları', 'Girişler, yetki değişiklikleri ve kaldırılan cihazlar.', [
        for (final a in auth.audit(limit: 15))
          Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text(
            auditLine(a, {for (final u in users) '${u['userId']}': '${u['username']}'}),
            style: const TextStyle(fontSize: 12.5))),
      ]),
    ]);
  }
}


const _auditLabels = {
  'login': 'Giriş yaptı', 'login.failed': 'Hatalı giriş denemesi', 'logout': 'Çıkış yaptı',
  'unlock.failed': 'Hatalı PIN denemesi', 'pin.set': 'PIN belirlendi',
  'pin.cleared_after_failures': 'PIN çok hatalı denendiği için silindi',
  'user.create': 'Hesap oluşturuldu', 'user.activation_issued': 'Aktivasyon kodu oluşturuldu',
  'user.activated': 'Hesap etkinleştirildi', 'activation.failed': 'Hatalı aktivasyon kodu',
  'user.password_reset': 'Şifre sıfırlandı', 'user.pin_reset': 'PIN sıfırlandı',
  'user.employee_link': 'Personel ile eşleştirildi',
  'user.role': 'Rol değişti', 'user.sessions_revoked': 'Oturumlar kapatıldı',
  'grant.add': 'Yetki eklendi', 'setting.update': 'Ayar değişti',
  'device.enroll': 'Cihaz eklendi', 'device.revoke': 'Cihaz kaldırıldı',
  'mfa.enroll': 'İki adımlı doğrulama kuruldu', 'mfa.verified': 'İki adımlı doğrulama geçildi',
  'mfa.failed': 'Hatalı doğrulama kodu',
};

/// "28.11 22:37 · Hesap oluşturuldu · mehmet", for the security list.
String auditLine(Map a, Map<String, String> names) {
  String two(int n) => n.toString().padLeft(2, '0');
  final at = DateTime.tryParse('${a['at']}')?.toLocal();
  final when = at == null ? '${a['at']}'
      : '${two(at.day)}.${two(at.month)} ${two(at.hour)}:${two(at.minute)}';
  final action = '${a['action']}';
  final who = names['${a['target']}'];
  return [when, _auditLabels[action] ?? action, if (who != null) who].join(' · ');
}
