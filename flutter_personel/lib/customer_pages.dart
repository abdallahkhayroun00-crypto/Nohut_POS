// Müşteri (read-only): Geri Bildirimler and Google İşletme Profili for the
// signed-in person's role. Windows serves them from its own review cache /
// Google link (`/api/work/reviews`, `/api/work/google`); replying stays on
// Windows. A missing grant shows the reason, never empty fake data.

import 'tr.dart';
import 'pos_api.dart';
import 'trendyol_live.dart' show reviewPlatformName;
import 'style.dart';
import 'work_page.dart' show WorkFormat;

String _stars(num? tenths) {
  if (tenths == null) return '—';
  final n = (tenths / 10).round().clamp(0, 5);
  return '${'★' * n}${'☆' * (5 - n)}';
}

String _day(Object? iso) {
  final d = DateTime.tryParse('$iso')?.toUtc().add(const Duration(hours: 3));
  if (d == null) return '';
  final s = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  return WorkFormat.day(s);
}

typedef _Fetch = Future<(int, Json)> Function();

/// Shared loader: 200 → body, 403 → reason, anything else → retry card.
class _Loader extends StatefulWidget {
  const _Loader({required this.title, required this.fetch, required this.builder, required this.icon});
  final String title;
  final IconData icon;
  final _Fetch fetch;
  final List<Widget> Function(BuildContext, Json) builder;
  @override
  State<_Loader> createState() => _LoaderState();
}

class _LoaderState extends State<_Loader> {
  Json? data;
  String? error;
  bool loading = true, denied = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { loading = true; error = null; });
    try {
      final (status, body) = await widget.fetch();
      if (!mounted) return;
      setState(() {
        if (status == 200) {
          data = body;
          denied = false;
        } else if (status == 403) {
          denied = true;
        } else {
          error = '${body['message'] ?? 'Bilgi alınamadı. İnternet bağlantınızı kontrol edin.'}';
        }
      });
    } on Object {
      if (mounted) setState(() => error = 'Windows’a ulaşılamadı.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        if (loading && data == null)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
        else if (denied)
          Card(child: NohutEmpty(icon: Icons.lock_outline,
            message: 'Bu bölüm için yetkiniz yok. Windows › Kullanıcılar’dan yetki verilebilir.'))
        else if (error != null && data == null)
          Card(child: NohutEmpty(icon: widget.icon, message: error!, action: 'Tekrar dene', onAction: _load))
        else if (data != null) ...widget.builder(context, data!),
      ]),
    ),
  );
}

class ReviewsPage extends StatefulWidget {
  const ReviewsPage({super.key, required this.api});
  final NohutApi api;
  @override
  State<ReviewsPage> createState() => _ReviewsPageState();
}

class _ReviewsPageState extends State<ReviewsPage> {
  /// Null: every platform.
  String? _platform;

  @override
  Widget build(BuildContext context) => _Loader(
    title: 'Geri Bildirimler',
    icon: Icons.star_outline,
    fetch: () => widget.api.work('GET', 'reviews'),
    builder: (context, d) {
      final nc = context.nohut;
      int i(Object? v) => v is num ? v.toInt() : 0;
      final all = rows(d['reviews']);
      final reviews = [for (final r in all) if (_platform == null || r['platform'] == _platform) r];
      return [
        NohutMetricGrid(minTileWidth: 150, children: [
          NohutMetric(label: 'Ortalama', value: d['average10'] is num ? '${((d['average10'] as num) / 10).toStringAsFixed(1)} ★' : '—',
            icon: Icons.star_outline),
          NohutMetric(label: 'Toplam', value: '${i(d['total'])}', icon: Icons.reviews_outlined),
          NohutMetric(label: 'Yanıt bekleyen', value: '${i(d['waiting'])}', icon: Icons.mark_chat_unread_outlined),
          NohutMetric(label: 'Okunmamış', value: '${i(d['unread'])}', icon: Icons.mail_outline),
        ]),
        const SizedBox(height: 12),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          for (final p in [null, 'trendyol_go', 'yemeksepeti', 'migros_yemek'])
            Padding(padding: const EdgeInsetsDirectional.only(end: 6, bottom: 8), child: ChoiceChip(
              key: ValueKey('review-platform-${p ?? 'all'}'),
              label: Text(p == null ? 'Tüm platformlar' : '${reviewPlatformName(p)} · ${all.where((r) => r['platform'] == p).length}'),
              selected: _platform == p, onSelected: (_) => setState(() => _platform = p))),
        ])),
        if (reviews.isEmpty)
          Card(child: NohutEmpty(icon: Icons.star_outline, message: 'Henüz yorum yok.'))
        else
          for (final r in reviews)
            Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  if (r['average'] is num) Text(_stars(r['average'] as num?), style: const TextStyle(fontSize: 16, color: Color(0xffC98A00))),
                  const Spacer(),
                  Text('${reviewPlatformName(r['platform'])} · ${_day(r['createdAt'])}',
                    style: TextStyle(color: nc.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ]),
                if ('${r['comment'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('${r['comment']}', style: const TextStyle(fontSize: 15, height: 1.3)),
                ],
                if (r['products'] is List && (r['products'] as List).isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text((r['products'] as List).join(' · '), style: TextStyle(color: nc.muted, fontSize: 12.5)),
                ],
                const SizedBox(height: 8),
                Text(switch ('${r['replyStatus']}') {
                  'answered' => 'Yanıtlandı${'${r['replyText'] ?? ''}'.isEmpty ? '' : ': ${r['replyText']}'}',
                  'pendingApproval' => 'Yanıt onay bekliyor',
                  'rejected' => 'Yanıt reddedildi',
                  'external' => 'Yanıt platformun panelinden verilir',
                  _ => 'Yanıt bekliyor',
                }, style: TextStyle(color: nc.muted, fontSize: 13, fontWeight: FontWeight.w600)),
              ]))),
        const SizedBox(height: 8),
        Text('Yorumları yanıtlamak Windows’tan yapılır.', style: TextStyle(color: nc.muted, fontSize: 12.5)),
      ];
    },
  );
}

class GooglePage extends StatelessWidget {
  const GooglePage({super.key, required this.api});
  final NohutApi api;

  static const _starWords = {'ONE': 10, 'TWO': 20, 'THREE': 30, 'FOUR': 40, 'FIVE': 50};

  @override
  Widget build(BuildContext context) => _Loader(
    title: 'Google İşletme Profili',
    icon: Icons.place_outlined,
    fetch: () => api.work('GET', 'google'),
    builder: (context, d) {
      final nc = context.nohut;
      if (d['connected'] != true) {
        return [Card(child: NohutEmpty(icon: Icons.link_off,
          message: 'Google İşletme Profili Windows üzerinde bağlı değil. Bağlandığında yorumlar burada görünür.'))];
      }
      final profile = d['profile'] is Map ? d['profile'] as Map : const {};
      final reviews = rows(d['reviews']);
      return [
        NohutMetricGrid(minTileWidth: 150, children: [
          NohutMetric(label: 'Ortalama', value: '${d['averageRating'] ?? '—'} ★', icon: Icons.star_outline,
            caption: '${profile['title'] ?? ''}'),
          NohutMetric(label: 'Yorum', value: '${d['totalReviewCount'] ?? '—'}', icon: Icons.reviews_outlined),
        ]),
        const SizedBox(height: 12),
        if (reviews.isEmpty)
          Card(child: NohutEmpty(icon: Icons.star_outline, message: 'Yorum yok.'))
        else
          for (final r in reviews)
            Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text(_stars(_starWords['${r['starRating']}']), style: const TextStyle(fontSize: 16, color: Color(0xffC98A00))),
                  const Spacer(),
                  Text(_day(r['createTime']), style: TextStyle(color: nc.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ]),
                if ('${r['comment'] ?? ''}'.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text('${r['comment']}', style: const TextStyle(fontSize: 15, height: 1.3)),
                ],
                const SizedBox(height: 8),
                Text(r['reviewReply'] is Map ? 'Yanıtlandı: ${(r['reviewReply'] as Map)['comment'] ?? ''}' : 'Yanıt bekliyor',
                  style: TextStyle(color: nc.muted, fontSize: 13, fontWeight: FontWeight.w600)),
              ]))),
        const SizedBox(height: 8),
        Text('Google yorumlarını yanıtlamak Windows veya Yönetici uygulamasından yapılır.',
          style: TextStyle(color: nc.muted, fontSize: 12.5)),
      ];
    },
  );
}
