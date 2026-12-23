
import 'tr.dart';
import 'models.dart';
import 'open_accounts.dart';
import 'pos_api.dart' show Json, money, rows;
import 'style.dart';

/// Masalar & Siparişler laid out like the Windows POS (owner 2026-12-19):
/// four quick numbers (Dolu Masa, Açık Gel-Al, Tahsil Edilecek, En Uzun
/// Oturan) and the "Açık Masalar" / "Bekleyen Gel-Al" lists with time open,
/// items and a status pill. Same widget on Personel and Yönetici.
int boardMinutes(Json o, DateTime now) {
  final at = DateTime.tryParse('${o['createdAt'] ?? o['openedAt'] ?? ''}');
  if (at == null) return 0;
  final m = now.toUtc().difference(at.toUtc()).inMinutes;
  return m < 0 ? 0 : m;
}

String boardDuration(int m) => m >= 2880 ? '${m ~/ 1440} gün' : m < 60 ? '$m dk' : '${m ~/ 60} sa ${(m % 60).toString().padLeft(2, '0')} dk';

int boardDue(Json o) {
  final due = o['dueCents'];
  if (due is int) return due < 0 ? 0 : due;
  final paid = o['paidCents'];
  final left = orderTotal(o) - (paid is int ? paid : 0);
  return left > 0 ? left : 0;
}

int boardPaid(Json o) => o['paidCents'] is int ? o['paidCents'] as int : 0;

String boardItems(Json o, {int limit = 3}) {
  final lines = orderLines(o);
  if (lines.isEmpty) return '';
  final shown = lines.take(limit).map((l) => '${l['qty'] ?? 1}× ${l['name'] ?? 'Ürün'}');
  final more = lines.length - limit;
  return [...shown, if (more > 0) '+$more ürün'].join(', ');
}

int boardItemCount(Json o) => orderLines(o).fold<int>(0, (n, l) => n + ((l['qty'] as num?)?.toInt() ?? 0));

/// (label, ink, fill) like the POS status pill.
/// Owner 2026-12-23: an order nobody has delivered or paid is late after 20
/// minutes, on every screen. New products start the clock again.
const lateAfterMinutes = 20;

bool boardLate(Json o, DateTime now) {
  if (o['deliveredAt'] != null || o['closed'] == true || o['cancelled'] == true) return false;
  if (boardDue(o) == 0 && orderTotal(o) > 0) return false;
  final from = DateTime.tryParse('${o['serviceStartedAt'] ?? o['createdAt'] ?? ''}');
  return from != null && now.difference(from).inMinutes >= lateAfterMinutes;
}

(String, Color, Color) boardStatus(Json o) {
  if (o['cancelled'] == true) return ('İptal', const Color(0xff8d3930), const Color(0xfff6e6e3));
  if (o['closed'] == true) return ('Kapalı', const Color(0xff60705f), const Color(0xffeeeeea));
  if (o['waitingOrder'] == true) return ('Kasayı bekliyor', const Color(0xff765720), const Color(0xfff7ecd4));
  if (rows(o['waitingPayments']).isNotEmpty) return ('Ödeme bekliyor', const Color(0xff765720), const Color(0xfff7ecd4));
  if (boardDue(o) == 0 && orderTotal(o) > 0) return ('Ödendi', const Color(0xff2C6E86), const Color(0xffE3F1F5));
  if (boardPaid(o) > 0) return ('Kısmi ödendi', const Color(0xff765720), const Color(0xfff7ecd4));
  return ('Açık', const Color(0xff765720), const Color(0xfffff1d6));
}

List<Json> openOf(List<Json> orders, String source) => orders
    .where((o) => o['source'] == source && o['closed'] != true && o['cancelled'] != true)
    .toList()
  ..sort((a, b) => '${a['createdAt']}'.compareTo('${b['createdAt']}'));

class TablesSummary extends StatelessWidget {
  const TablesSummary({super.key, required this.orders, required this.now, this.tables = 5});
  final List<Json> orders;
  final DateTime now;
  final int tables;

  @override
  Widget build(BuildContext context) {
    final masa = openOf(orders, 'Masa'), gelAl = openOf(orders, 'Gel-Al');
    final busy = {for (final o in masa) o['table']}.length;
    final due = [...masa, ...gelAl].fold<int>(0, (n, o) => n + boardDue(o));
    Json? longest;
    for (final o in masa) {
      if (longest == null || boardMinutes(o, now) > boardMinutes(longest, now)) longest = o;
    }
    return NohutMetricGrid(minTileWidth: 160, children: [
      NohutMetric(key: const ValueKey('board-busy'), label: 'Dolu Masa', value: '$busy / $tables',
          icon: Icons.table_restaurant_outlined, caption: '${tables - busy} boş masa'),
      NohutMetric(label: 'Açık Gel-Al', value: '${gelAl.length}', icon: Icons.shopping_bag_outlined,
          caption: 'Hazırlanan / ödeme bekleyen'),
      NohutMetric(key: const ValueKey('board-due'), label: 'Tahsil Edilecek', value: money(due),
          icon: Icons.payments_outlined, caption: 'Açık masa ve Gel-Al kalanı'),
      NohutMetric(label: 'En Uzun Oturan', value: longest == null ? '—' : boardDuration(boardMinutes(longest, now)),
          icon: Icons.timer_outlined, caption: longest == null ? 'Açık masa yok' : 'Masa ${longest['table']}'),
    ]);
  }
}

/// "Açık Masalar" and "Bekleyen Gel-Al" rows, oldest first.
class OpenOrderLists extends StatelessWidget {
  const OpenOrderLists({super.key, required this.orders, required this.now, required this.onTap,
    this.accounts = const [], this.onAccount});
  final List<Json> orders;
  /// Named Gel-Al accounts; their orders are not "Bekleyen Gel-Al".
  final List<OpenAccount> accounts;
  final ValueChanged<OpenAccount>? onAccount;
  final DateTime now;
  final ValueChanged<Json> onTap;

  @override
  Widget build(BuildContext context) {
    final onAccountIds = {for (final a in accounts) for (final o in a.orders) o['id']};
    final masa = openOf(orders, 'Masa');
    final gelAl = [for (final o in openOf(orders, 'Gel-Al')) if (!onAccountIds.contains(o['id'])) o];
    final nc = context.nohut;
    Widget head(String t, int n) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
          child: Row(children: [
            Text(t, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: nc.heading)),
            const SizedBox(width: 8),
            CircleAvatar(radius: 11, backgroundColor: NohutStyle.green,
                child: Text('$n', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800))),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      head('Açık Masalar', masa.length),
      if (masa.isEmpty) _empty(context, 'Tüm masalar boş.'),
      for (final o in masa) OpenOrderRow(order: o, now: now, onTap: () => onTap(o)),
      head('Bekleyen Gel-Al', gelAl.length),
      if (gelAl.isEmpty) _empty(context, 'Bekleyen Gel-Al yok.'),
      for (final o in gelAl) OpenOrderRow(order: o, now: now, onTap: () => onTap(o)),
      if (accounts.isNotEmpty || onAccount != null) ...[
        head('Açık Hesaplar', accounts.length),
        if (accounts.isEmpty) _empty(context, 'İsimli açık hesap yok. Gel-Al siparişine isim yazınca burada durur.'),
        for (final a in accounts) OpenAccountRow(account: a, onTap: () => onAccount?.call(a)),
      ],
    ]);
  }

  Widget _empty(BuildContext context, String t) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: Padding(padding: const EdgeInsets.all(14), child: Text(t, style: TextStyle(color: context.nohut.muted))),
      );
}

class OpenOrderRow extends StatelessWidget {
  const OpenOrderRow({super.key, required this.order, required this.now, required this.onTap});
  final Json order;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    final o = order;
    final mins = boardMinutes(o, now);
    final late = boardLate(o, now);
    final title = o['source'] == 'Masa'
        ? 'Masa ${o['table'] ?? '—'}'
        : 'Gel-Al${o['waitingOrder'] == true ? '' : ' #${o['dailyNumber'] ?? o['id'] ?? ''}'}${'${o['customerName'] ?? o['guestName'] ?? ''}'.trim().isEmpty ? '' : ' · ${o['customerName'] ?? o['guestName']}'}';
    final items = boardItems(o);
    final staff = '${o['owner'] ?? o['staffName'] ?? ''}'.trim();
    final status = boardStatus(o);
    final remaining = boardDue(o);
    return Card(
      key: ValueKey('board-order-${o['id']}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 12, 12),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: nc.ink))),
                const SizedBox(width: 8),
                Icon(Icons.timer_outlined, size: 14, color: late ? nc.danger : nc.muted),
                const SizedBox(width: 2),
                Text(boardDuration(mins), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: late ? nc.danger : nc.muted)),
              ]),
              if (items.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 3),
                    child: Text(items, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: nc.muted))),
              Text([
                if (boardItemCount(o) > 0) '${boardItemCount(o)} ürün',
                if (staff.isNotEmpty) staff,
              ].join(' · '), style: TextStyle(fontSize: 12, color: nc.muted)),
            ])),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(money(remaining > 0 ? remaining : orderTotal(o)),
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: nc.ink)),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(color: status.$3, borderRadius: BorderRadius.circular(14)),
                child: Text(status.$1, style: TextStyle(color: status.$2, fontWeight: FontWeight.w700, fontSize: 12)),
              ),
            ]),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, color: nc.muted),
          ]),
        ),
      ),
    );
  }
}

