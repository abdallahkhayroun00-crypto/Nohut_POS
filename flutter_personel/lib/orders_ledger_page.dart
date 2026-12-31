/// Tüm Siparişler (owner 2026-12-22, like the Windows POS): every order of a
/// month with its channel, brüt, platform cut and net.
library;


import 'tr.dart';
import 'cloud_link.dart';
import 'cloud_overview.dart' show CloudOverview;
import 'pos_api.dart' show money, rows, requestId;
import 'style.dart';
import 'work_page.dart' show WorkFormat;

const _channels = {'masa': 'Masa', 'gel_al': 'Gel-Al', 'trendyol': 'Trendyol Go', 'yemeksepeti': 'Yemeksepeti', 'migros': 'Migros Yemek'};

/// One row; [counted] cents follow Genel Bakış: what was paid for Masa and
/// Gel-Al, the whole amount for a delivered platform order.
class LedgerRow {
  LedgerRow(Json o)
      : id = '${o['id']}', channel = _channels['${o['channel']}'] ?? '${o['channel']}', day = '${o['day']}',
        time = '${o['time'] ?? ''}', number = o['number'], table = o['table'], items = '${o['items'] ?? ''}',
        cancelled = o['cancelled'] == true, gross = _n(o['grossCents']) ?? 0, paid = _n(o['paidCents']),
        cut = o['cut'] is num ? (o['cut'] as num).toDouble() : null,
        localOrderId = _n(o['localOrderId']), deleteRevision = _n(o['deleteRevision']),
        deleteEpoch = o['deleteEpoch'] is String ? o['deleteEpoch'] as String : null;
  static int? _n(Object? v) => v is num ? v.toInt() : null;
  final String id, channel, day, time, items;
  final Object? number, table;
  final bool cancelled;
  final int? localOrderId, deleteRevision;
  final String? deleteEpoch;
  bool get canDelete => local && localOrderId != null && localOrderId! > 0 &&
      deleteRevision != null && deleteRevision! > 0 && deleteEpoch != null;
  final int gross;
  final int? paid;
  final double? cut;
  bool get local => channel == 'Masa' || channel == 'Gel-Al';
  int get counted => cancelled ? 0 : local ? (paid ?? 0) : gross;
  int get unpaid => cancelled || !local ? 0 : (gross - (paid ?? 0)).clamp(0, gross);
  int? get fee => cancelled || local ? 0 : cut == null ? null : (gross * cut!).round();
  int? get net => fee == null ? null : counted - fee!;
}

class OrdersLedger extends StatefulWidget {
  const OrdersLedger({super.key, required this.link, required this.day});
  final CloudLink? link;
  final String day;
  @override
  State<OrdersLedger> createState() => _OrdersLedgerState();
}

class _OrdersLedgerState extends State<OrdersLedger> {
  static const _months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
  late DateTime month = DateTime.utc(int.parse(widget.day.substring(0, 4)), int.parse(widget.day.substring(5, 7)));
  List<LedgerRow>? orders;
  String? error, channel;
  int shown = 60;
  // Pending/acknowledged requests stay non-repeatable even while the mirror is stale.
  final _deletes = <String, String>{};
  final _deleted = <String>{};
  final _checking = <String>{};

  @override
  void initState() { super.initState(); _load(); }

  bool get _current => widget.day.startsWith(WorkFormat.iso(month).substring(0, 7));

  Future<void> _load() async {
    final link = widget.link, asked = month;
    setState(() { orders = null; error = null; shown = 60; });
    if (link == null) return setState(() => error = 'Bu liste bulut uygulamasında açılır.');
    try {
      final r = await link.read('nohut_owner_orders_view', {'p_from': WorkFormat.iso(month),
        'p_to': _current ? widget.day : WorkFormat.iso(DateTime.utc(month.year, month.month + 1, 0))});
      if (!mounted || asked != month) return;
      setState(() {
        if (r['status'] == 'ok') { orders = [for (final o in rows(r['orders'])) LedgerRow(o)]; }
        else { error = r['status'] == 'forbidden' ? 'Bu bölüm için yetkiniz yok.' : 'Siparişler alınamadı.'; }
      });
    } catch (_) {
      if (mounted && asked == month) setState(() => error = 'Siparişler alınamadı. Bağlantınızı kontrol edin.');
    }
  }

  void _notice(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _checkDelete(LedgerRow o, String id) async {
    final link = widget.link;
    if (link == null || _checking.contains(o.id)) return;
    setState(() => _checking.add(o.id));
    try {
      final (status, message) = await link.waitCommand(id);
      if (!mounted) return;
      if (status == 'confirmed') {
        setState(() { _deletes.remove(o.id); _deleted.add(o.id); });
        _notice('Sipariş silindi. Raporlar eşitleniyor.');
        await _load();
      } else if (status == 'rejected') {
        setState(() => _deletes.remove(o.id));
        _notice(message ?? 'Sipariş silinemedi. Listeyi yenileyin.');
        await _load();
      } else {
        _notice('Nohut POS onayı bekleniyor. Tekrar silmeyin.');
      }
    } catch (_) {
      _notice('İşlem sonucu alınamadı. Durumu yeniden kontrol edin.');
    } finally {
      if (mounted) setState(() => _checking.remove(o.id));
    }
  }

  Future<void> _delete(LedgerRow o) async {
    if (!o.canDelete || _deleted.contains(o.id) || _deletes.containsKey(o.id)) return;
    final link = widget.link;
    if (link == null) return;
    String reason = '';
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: Text('Sipariş #${o.number ?? ''} silinsin mi?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Toplam: ${money(o.gross)} · Tahsilat: ${money(o.paid ?? 0)}'),
          const SizedBox(height: 8),
          const Text('Sipariş raporlardan çıkar, kayıt arşivde kalır. Gerçek ödeme iadesi yapılmaz.'),
          const SizedBox(height: 12),
          TextField(maxLength: 500, decoration: const InputDecoration(labelText: 'Silme nedeni'),
            onChanged: (v) => update(() => reason = v)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          TextButton(onPressed: reason.trim().isEmpty ? null : () => Navigator.pop(ctx, true),
            child: const Text('Sil (Arşive Taşı)')),
        ],
      )));
    if (!mounted || accepted != true || _deletes.containsKey(o.id)) return;
    final id = requestId();
    setState(() => _deletes[o.id] = id);
    try {
      await link.enqueue('delete_order', {'requestId': id, 'action': 'delete',
        'orderId': o.localOrderId, 'expectedRevision': o.deleteRevision,
        'expectedAuthorityEpoch': o.deleteEpoch, 'confirmed': true, 'reason': reason.trim()});
    } catch (_) {
      // The reply may have been lost. Check the original request, never enqueue another.
      _notice('Gönderim sonucu belirsiz. İşlem durumunu kontrol edin.');
    }
    if (mounted) await _checkDelete(o, id);
  }

  void _go(int n) { month = DateTime.utc(month.year, month.month + n); _load(); }

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final all = orders ?? const <LedgerRow>[];
    final list = channel == null ? all : all.where((o) => o.channel == channel).toList();
    final live = list.where((o) => !o.cancelled).toList();
    final gross = live.fold(0, (n, o) => n + o.counted), unpaid = live.fold(0, (n, o) => n + o.unpaid);
    final known = live.every((o) => o.fee != null);
    final fee = live.fold(0, (n, o) => n + (o.fee ?? 0));
    Widget sum(String label, String value, String key, Color color) => Expanded(child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(color: Color(0xffBFD6C8), fontSize: 12.5, fontWeight: FontWeight.w700)),
        FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(value, key: ValueKey(key),
            style: TextStyle(color: color, fontSize: 21, fontWeight: FontWeight.w900))),
      ]));
    String? last;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(child: Row(children: [
        IconButton(key: const ValueKey('ledger-prev'), tooltip: 'Önceki ay', onPressed: () => _go(-1), icon: const Icon(Icons.chevron_left)),
        Expanded(child: Text('${_months[month.month - 1]} ${month.year}', key: const ValueKey('ledger-month'),
            textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
        IconButton(key: const ValueKey('ledger-next'), tooltip: 'Sonraki ay', onPressed: _current ? null : () => _go(1), icon: const Icon(Icons.chevron_right)),
      ])),
      Align(alignment: AlignmentDirectional.centerEnd, child: TextButton.icon(
        onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Yenile'))),
      const SizedBox(height: 10),
      if (error != null) Card(child: NohutEmpty(icon: Icons.receipt_long_outlined, message: error!, action: 'Tekrar dene', onAction: _load))
      else if (orders == null) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
      else ...[
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: NohutStyle.green, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              sum('Brüt', money(gross), 'ledger-gross', Colors.white), const SizedBox(width: 10),
              sum('Kesinti', known ? money(fee) : '—', 'ledger-fee', Colors.white), const SizedBox(width: 10),
              sum('Net · tahmini', known ? money(gross - fee) : '—', 'ledger-net', const Color(0xffE2C47E)),
            ]),
            const SizedBox(height: 8),
            Text(['${live.length} sipariş', if (list.length > live.length) '${list.length - live.length} iptal',
              if (unpaid > 0) 'ödenmemiş ${money(unpaid)}'].join(' · '), key: const ValueKey('ledger-count'),
              style: const TextStyle(color: Color(0xffBFD6C8), fontWeight: FontWeight.w600)),
          ])),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final c in <String?>[null, ..._channels.values])
            if (c == null || all.any((o) => o.channel == c)) ChoiceChip(
              key: ValueKey('ledger-channel-${c ?? 'all'}'), showCheckmark: false, selected: channel == c,
              avatar: c == null ? null : CircleAvatar(radius: 5, backgroundColor: CloudOverview.channelColors[c]),
              label: Text('${c ?? 'Tümü'} · ${c == null ? all.length : all.where((o) => o.channel == c).length}'),
              onSelected: (_) => setState(() { channel = c; shown = 60; })),
        ]),
        const SizedBox(height: 6),
        if (list.isEmpty) const Card(child: NohutEmpty(icon: Icons.receipt_long_outlined, message: 'Bu ay sipariş yok.')),
        for (final o in list.take(shown)) ...[
          if (last != (last = o.day)) Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
              child: Text(WorkFormat.day(o.day), style: TextStyle(color: nc.muted, fontWeight: FontWeight.w700))),
          _row(o),
        ],
        if (list.length > shown) TextButton(key: const ValueKey('ledger-more'), onPressed: () => setState(() => shown += 100),
            child: Text('${list.length - shown} sipariş daha')),
        const SizedBox(height: 8),
        Text('Masa ve Gel-Al ödenen tutarla sayılır. Online kesinti yüzdesi Nohut POS ayarından gelir; Net tahminidir.',
            style: TextStyle(color: nc.muted, fontSize: 12.5)),
      ],
    ]);
  }

  Widget _row(LedgerRow o) {
    final nc = context.nohut, faded = o.cancelled ? nc.muted : nc.ink;
    final color = CloudOverview.channelColors[o.channel] ?? nc.heading;
    final table = '${o.table ?? ''}';
    final name = o.channel == 'Masa' ? (table.startsWith('Masa') ? table : 'Masa $table') : '${o.channel}${o.number == null ? '' : ' #${o.number}'}';
    return Card(key: ValueKey('ledger-${o.id}'), clipBehavior: Clip.antiAlias, margin: const EdgeInsets.only(bottom: 6),
      child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(width: 5, color: o.cancelled ? nc.outline : color),
        Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 10), child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: TextStyle(fontWeight: FontWeight.w700, color: faded)),
            Text([o.time, if (o.cancelled) 'İptal' else if (o.unpaid > 0) 'Ödenmemiş ${money(o.unpaid)}'].where((x) => x.isNotEmpty).join(' · '),
                style: TextStyle(color: o.unpaid > 0 ? nc.danger : nc.muted, fontSize: 12.5)),
            if (o.items.isNotEmpty) Text(o.items, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: nc.muted, fontSize: 12.5)),
          ])),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(money(o.gross), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: faded,
                decoration: o.cancelled ? TextDecoration.lineThrough : null)),
            if (!o.local && !o.cancelled) Text(o.cut == null ? 'kesinti —' : '−%${(o.cut! * 100).toStringAsFixed(1).replaceAll('.', ',')} · Net ${money(o.net!)}',
                style: TextStyle(color: nc.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
            if (_deleted.contains(o.id)) const Text('Eşitleniyor…')
            else if (_deletes.containsKey(o.id)) TextButton(onPressed: _checking.contains(o.id) ? null : () => _checkDelete(o, _deletes[o.id]!), child: const Text('Silme durumu'))
            else if (o.canDelete) TextButton.icon(key: ValueKey('ledger-delete-${o.id}'),
              onPressed: () => _delete(o), icon: const Icon(Icons.delete_outline, size: 15), label: const Text('Sil'),
              style: TextButton.styleFrom(foregroundColor: nc.danger)),
          ]),
        ]))),
      ])));
  }
}
