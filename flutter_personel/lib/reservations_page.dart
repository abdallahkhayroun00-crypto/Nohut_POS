import 'package:url_launcher/url_launcher.dart';

import 'tr.dart';
import 'pos_api.dart';
import 'style.dart';

/// Rezervasyonlar on the Personel / Yönetim APK (owner 2026-12-18): same data
/// and rules as Windows; every button is a command Windows validates.
class ReservationsPage extends StatelessWidget {
  const ReservationsPage({super.key, required this.c, required this.staffId});
  final PersonelController c;
  final int? Function() staffId;

  static const statusText = {
    'awaitingConfirmation': 'Onay Bekliyor',
    'confirmed': 'Onaylandı',
    'checkedIn': 'Misafir Geldi',
    'completed': 'Tamamlandı',
    'cancelled': 'İptal Edildi',
    'expired': 'Süresi Doldu',
    'noShow': 'Gelmedi',
    'rejected': 'Reddedildi',
    'requested': 'Talep Alındı',
    'pendingAuthority': 'İşlem Bekliyor',
  };

  static String istanbulDate(DateTime t) => t.toUtc().add(const Duration(hours: 3)).toIso8601String().substring(0, 10);
  static String hhmm(Object? iso) {
    final t = DateTime.tryParse('$iso')?.toUtc().add(const Duration(hours: 3));
    return t == null ? '—' : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  /// DateTime.parse normalizes impossible dates (e.g. 30 February).
  /// Round-trip the ISO day so the UI never submits a different day.
  static bool validDay(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse('${value}T00:00:00Z');
    return parsed != null && parsed.toIso8601String().substring(0, 10) == value;
  }

  static bool live(Json r) => r['status'] == 'confirmed' || r['status'] == 'awaitingConfirmation';

  Future<bool> _send(BuildContext context, String action, Json extra) =>
      sendAction(context, c, staffId, action, extra);

  static Future<bool> sendAction(BuildContext context, PersonelController c, int? Function() staffId,
      String action, Json extra) async {
    final messenger = ScaffoldMessenger.of(context);
    final error = await c.orderAction({
      'requestId': requestId(),
      'expectedRevision': c.revision,
      'staffId': staffId(),
      'action': action,
      ...extra,
    });
    messenger.showSnackBar(SnackBar(content: Text(error ?? 'Kaydedildi ✓')));
    return error == null;
  }

  /// Rezervasyon from the Sipariş tab (third type next to Masa and Gel-Al):
  /// the cart becomes the optional pre-order.
  static Future<bool> openForm(BuildContext context, PersonelController c, int? Function() staffId,
          {List<Json> lines = const []}) =>
      ReservationsPage(c: c, staffId: staffId)._form(context, null, lines);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final raw = rows(c.state['reservations']);
        final all = raw.where((r) => DateTime.tryParse('${r['start']}') != null).toList()
          ..sort((a, b) => DateTime.parse('${a['start']}').compareTo(DateTime.parse('${b['start']}')));
        final invalidCount = raw.length - all.length;
        final today = istanbulDate(DateTime.now());
        final days = <String, List<Json>>{};
        for (final r in all) {
          final d = istanbulDate(DateTime.parse('${r['start']}'));
          if (d.compareTo(today) < 0 || (d.compareTo(today) > 0 && !live(r))) continue;
          days.putIfAbsent(d, () => []).add(r);
        }
        return Scaffold(
          appBar: AppBar(title: const Text('Rezervasyonlar')),
          floatingActionButton: FloatingActionButton.extended(
            key: const ValueKey('new-reservation'),
            onPressed: () => _form(context),
            icon: const Icon(Icons.add),
            label: const Text('Yeni Rezervasyon'),
          ),
          body: days.isEmpty && invalidCount == 0
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: SizedBox(width: 420,
                  child: NohutEmpty(icon: Icons.event_seat_outlined, message: 'Yakında rezervasyon yok.'))))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
                  if (invalidCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text('$invalidCount rezervasyonun tarihi geçersiz. Kasadan kontrol edin.',
                          style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ),
                  for (final e in days.entries) ...[
                    NohutSection(e.key == today ? 'Bugün' : _dayLabel(e.key)),
                    Card(
                      child: Column(children: [
                        for (final r in e.value)
                          ListTile(
                            onTap: () => _detail(context, r),
                            leading: Text(hhmm(r['start']), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                            title: Text('${r['name']} · ${r['party']} kişi', style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('${tablesLabel(r)} · ${r['ref']}'
                                '${rows((r['preorder'])).isEmpty ? '' : ' · ön sipariş'}'),
                            trailing: _StatusChip(statusText['${r['status']}'] ?? '${r['status']}', '${r['status']}'),
                          ),
                      ]),
                    ),
                  ],
                ]),
        );
      },
    );
  }

  static String _dayLabel(String d) {
    const days = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];
    const months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
    final t = DateTime.parse('${d}T12:00:00Z');
    return '${t.day} ${months[t.month - 1]} ${days[t.weekday - 1]}';
  }

  void _detail(BuildContext context, Json r) {
    final pre = rows(r['preorder']);
    final late = DateTime.now().toUtc().isAfter(DateTime.parse('${r['start']}').add(const Duration(minutes: 15)));
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('REZERVASYON · ${r['ref']}', style: const TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w800)),
            Text('${r['name']}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            Text('${hhmm(r['start'])} · ${r['party']} kişi · ${tablesLabel(r)} · ${r['source'] ?? ''}'),
            if (r['note'] != null) Text('Not: ${r['note']}'),
            const SizedBox(height: 8),
            Align(alignment: AlignmentDirectional.centerStart, child: _StatusChip(statusText['${r['status']}'] ?? '${r['status']}', '${r['status']}')),
            if (pre.isNotEmpty) ...[
              const Divider(height: 24),
              for (final l in pre) Text('${l['qty']}× ${l['name']}'),
              Text('Tahmini ${money(pre.fold<int>(0, (n, l) => n + ((l['cents'] as int?) ?? 0) * ((l['qty'] as int?) ?? 1)))} · ödeme değil',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ],
            const SizedBox(height: 14),
            if (r['status'] == 'confirmed')
              FilledButton(
                key: const ValueKey('reservation-checkin'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: () async {
                  Navigator.pop(ctx);
                  final planned = (r['tables'] as List?) ?? const [];
                  int? table;
                  if (planned.isEmpty) {
                    // Booked without a table: choose a free one now.
                    table = await showDialog<int>(
                        context: context,
                        builder: (d) => SimpleDialog(title: const Text('Hangi masa?'), children: [
                              for (var t = 1; t <= 5; t++)
                                SimpleDialogOption(
                                    key: ValueKey('seat-table-$t'), onPressed: () => Navigator.pop(d, t), child: Text('Masa $t')),
                            ]));
                    if (table == null) return;
                  }
                  if (!context.mounted) return;
                  _send(context, 'reservation.checkIn', {'reservationId': r['id'], 'table': ?table});
                },
                child: Text(((r['tables'] as List?) ?? const []).isEmpty
                    ? 'Misafir Geldi · masa seç'
                    : 'Misafir Geldi · Masa ${(r['tables'] as List).first} açılır'),
              ),
            if (live(r) && r['whatsappUrl'] != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.chat_outlined),
                onPressed: () async {
                  Navigator.pop(ctx);
                  if (await launchUrl(Uri.parse('${r['whatsappUrl']}'), mode: LaunchMode.externalApplication)) {
                    if (context.mounted) await _send(context, 'reservation.whatsappRequested', {'reservationId': r['id']});
                  }
                },
                label: Text(r['contactState'] == 'requested' ? 'WhatsApp Mesajını Tekrar Aç' : "WhatsApp'tan Onay İste"),
              ),
              if (r['contactState'] == 'requested' || r['status'] == 'awaitingConfirmation')
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.verified_outlined),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                        context: ctx,
                        builder: (d) => AlertDialog(
                              title: const Text('Müşteri onayladı mı?'),
                              content: const Text('Müşterinin WhatsApp\'tan "ONAYLIYORUM" cevabını gördüyseniz kaydedin.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
                                FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Evet, onayladı')),
                              ],
                            ));
                    if (ok == true && ctx.mounted) {
                      Navigator.pop(ctx);
                      await _send(context, 'reservation.whatsappConfirmed', {'reservationId': r['id']});
                    }
                  },
                  label: const Text('Müşteri Onayladı'),
                ),
              if (r['contactState'] == 'customerReplied') const Text("Müşteri WhatsApp'tan onayladı", textAlign: TextAlign.center),
            ],
            if (r['phone'] != null)
              TextButton.icon(
                  onPressed: () => launchUrl(Uri.parse('tel:${r['phone']}')), icon: const Icon(Icons.call), label: Text('Ara · ${r['phone']}')),
            if (live(r))
              Wrap(spacing: 8, children: [
                OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _form(context, r);
                    },
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Düzenle')),
                if (r['status'] == 'confirmed' && late)
                  OutlinedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _send(context, 'reservation.noShow', {'reservationId': r['id']});
                      },
                      child: const Text('Gelmedi')),
                OutlinedButton.icon(
                    onPressed: () async {
                      final reason = await _askReason(ctx, r);
                      if (reason == null || !ctx.mounted) return;
                      Navigator.pop(ctx);
                      await _send(context, 'reservation.cancel', {'reservationId': r['id'], 'reason': reason});
                    },
                    icon: const Icon(Icons.event_busy_outlined),
                    label: const Text('İptal Et')),
              ]),
          ]),
        ),
      ),
    );
  }

  Future<String?> _askReason(BuildContext context, Json r) {
    final reason = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, update) => AlertDialog(
          title: Text('${r['ref']} iptal edilsin mi?'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 6, children: [
              for (final q in ['Müşteri iptal etti', 'Ulaşılamadı', 'Restoran kapalı'])
                ActionChip(label: Text(q), onPressed: () => update(() => reason.text = q)),
            ]),
            TextField(controller: reason, decoration: const InputDecoration(labelText: 'İptal nedeni *'), onChanged: (_) => update(() {})),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Vazgeç')),
            FilledButton(
                onPressed: reason.text.trim().isEmpty ? null : () => Navigator.pop(d, reason.text.trim()), child: const Text('İptal Et')),
          ],
        ),
      ),
    );
  }

  Future<bool> _form(BuildContext context, [Json? r, List<Json> lines = const []]) async {
    final start = r == null ? null : DateTime.parse('${r['start']}').toUtc().add(const Duration(hours: 3));
    String two(int n) => n.toString().padLeft(2, '0');
    final phone = TextEditingController(text: '${r?['phone'] ?? ''}');
    final name = TextEditingController(text: '${r?['name'] ?? ''}');
    final date = TextEditingController(
        text: start == null ? istanbulDate(DateTime.now()) : '${start.year}-${two(start.month)}-${two(start.day)}');
    final time = TextEditingController(text: start == null ? '' : '${two(start.hour)}:${two(start.minute)}');
    final note = TextEditingController(text: '${r?['note'] ?? ''}');
    final contact = TextEditingController(text: '${r?['contact'] ?? ''}');
    var party = (r?['party'] as int?) ?? 2;
    final tables = <int>{...((r?['tables'] as List?) ?? const []).cast<int>()};
    var source = '${r?['source'] ?? 'Telefon'}';
    if (!const ['Telefon', 'WhatsApp', 'Instagram', 'Yerinde'].contains(source) && source != 'Website') source = 'Telefon';
    final customers = rows(c.state['customers']);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(builder: (d, update) {
        var digits = phone.text.replaceAll(RegExp(r'\D'), '');
        if (digits.startsWith('90') && digits.length > 10) digits = digits.substring(2);
        if (digits.startsWith('0')) digits = digits.substring(1);
        final hints = digits.length < 3
            ? const <Json>[]
            : customers.where((x) => '${x['phone']}'.replaceAll(RegExp(r'\D'), '').contains(digits)).take(4).toList();
        // Instagram DMs and walk-ins may come without a number.
        final phoneOk = phone.text.replaceAll(RegExp(r'\D'), '').length >= 10 ||
            (phone.text.trim().isEmpty && (source == 'Instagram' || source == 'Yerinde'));
        final valid = name.text.trim().isNotEmpty &&
            phoneOk &&
            validDay(date.text.trim()) &&
            RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time.text.trim());
        return AlertDialog(
          title: Text(r == null ? (lines.isEmpty ? 'Yeni Rezervasyon' : 'Yeni Rezervasyon · ön sipariş') : 'Düzenle · ${r['ref']}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Telefon *', hintText: '0537 …'),
                  onChanged: (_) => update(() {})),
              for (final x in hints)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.person_search_outlined),
                  title: Text('${x['name']}'),
                  subtitle: Text('${x['phone']}'),
                  onTap: () => update(() {
                    phone.text = '${x['phone']}';
                    name.text = '${x['name']}';
                  }),
                ),
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Misafir adı *'), onChanged: (_) => update(() {})),
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: date,
                        decoration: InputDecoration(labelText: 'Tarih (YYYY-AA-GG)',
                            errorText: validDay(date.text.trim()) ? null : 'Geçersiz tarih'),
                        onChanged: (_) => update(() {}))),
                const SizedBox(width: 8),
                Expanded(
                    child: TextField(
                        controller: time,
                        decoration: const InputDecoration(labelText: 'Saat (SS:DD) *'),
                        onChanged: (_) => update(() {}))),
              ]),
              Row(children: [
                const Text('Kişi'),
                const Spacer(),
                IconButton(onPressed: party > 1 ? () => update(() => party--) : null, icon: const Icon(Icons.remove_circle_outline)),
                Text('$party', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                IconButton(onPressed: party < 200 ? () => update(() => party = party + 5 > 200 ? 200 : party + 5) : null, icon: const Text('+5')),
                IconButton(onPressed: party < 200 ? () => update(() => party++) : null, icon: const Icon(Icons.add_circle_outline)),
              ]),
              Wrap(spacing: 6, children: [
                for (var t = 1; t <= 5; t++)
                  FilterChip(
                      label: Text('Masa $t'),
                      selected: tables.contains(t),
                      onSelected: (on) => update(() => on ? tables.add(t) : tables.remove(t))),
              ]),
              if (source != 'Website')
                DropdownButtonFormField<String>(
                  initialValue: source,
                  decoration: const InputDecoration(labelText: 'Kaynak'),
                  items: [for (final s in ['Telefon', 'WhatsApp', 'Instagram', 'Yerinde']) DropdownMenuItem(value: s, child: Text(s))],
                  onChanged: (v) => update(() => source = v!),
                ),
              if (source == 'Instagram')
                TextField(
                    controller: contact,
                    maxLength: 60,
                    decoration: const InputDecoration(
                        labelText: 'Instagram adı', hintText: '@kullaniciadi · numara yoksa telefon boş kalabilir')),
              TextField(controller: note, maxLength: 300, decoration: const InputDecoration(labelText: 'Not')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: valid ? () => Navigator.pop(d, true) : null, child: const Text('Kaydet')),
          ],
        );
      }),
    );
    if (ok != true || !context.mounted) return false;
    return _send(context, r == null ? 'reservation.create' : 'reservation.edit', {
      if (r == null && lines.isNotEmpty) 'lines': lines,
      'reservationId': ?r?['id'],
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      'date': date.text.trim(),
      'time': time.text.trim(),
      'party': party,
      'tables': (tables.toList()..sort()),
      'source': source,
      'contact': source == 'Instagram' ? contact.text.trim() : '',
      'note': note.text.trim(),
    });
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.text, this.status);
  final String text, status;
  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (status) {
      'confirmed' => (const Color(0xffE3F2E8), const Color(0xff1F6B45)),
      'awaitingConfirmation' => (const Color(0xffFDF1D6), const Color(0xff7A5514)),
      'checkedIn' => (const Color(0xff1F6B45), Colors.white),
      _ => (const Color(0xffF3E1DC), const Color(0xff8B2F19)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
      child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: fg)),
    );
  }
}

String tablesLabel(Map r) {
  final t = (r['tables'] as List?) ?? const [];
  return t.isEmpty ? 'Masa atanmadı' : 'Masa ${t.join(' + ')}';
}

