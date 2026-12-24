/// "Yenilikler" once after every update, on the APK and in the browser, in the
/// language of the app (owner 2026-12-24). What was seen is kept by the title
/// of the newest part: the browser app has no build number.
library;

import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app_update.dart' show AppNews, parseAppNews;
import 'style.dart';
import 'tr.dart';
import 'week_look.dart' show weekGold, weekSoft;

const _key = 'seen_news';

/// The parts above the one seen last, at most four. Never seen any: the newest.
List<AppNews> unseenNews(List<AppNews> all, String? seen) {
  if (all.isEmpty || seen == all.first.date) return const [];
  final at = all.indexWhere((n) => n.date == seen);
  return all.take(at < 0 ? 1 : at.clamp(1, 4)).toList();
}

/// Lies over the app until "Tamam". Not a route: it is above both apps.
class NewsPopup extends StatefulWidget {
  const NewsPopup({super.key, this.storage = const FlutterSecureStorage()});
  final FlutterSecureStorage storage;
  @override
  State<NewsPopup> createState() => _NewsPopupState();
}

class _NewsPopupState extends State<NewsPopup> {
  List<AppNews> _news = const [];
  String _newest = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final all = parseAppNews(await rootBundle.loadString('assets/yenilikler.txt'));
      final news = unseenNews(all, await widget.storage.read(key: _key));
      if (mounted && news.isNotEmpty) setState(() { _news = news; _newest = all.first.date; });
    } catch (_) {/* news are never worth a problem */}
  }

  void _close() {
    setState(() => _news = const []);
    unawaited(widget.storage.write(key: _key, value: _newest).catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) => _news.isEmpty ? const SizedBox.shrink() : NewsCard(news: _news, onClose: _close);
}

class NewsCard extends StatelessWidget {
  const NewsCard({super.key, required this.news, required this.onClose});
  final List<AppNews> news;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final nc = context.nohut;
    // "24 Aralık 2026 · Yorumlarda isim": the day above, the subject as title.
    Widget part(AppNews n) {
      final title = tr(n.date).split(' · ');
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${title.first}¦', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: nc.muted)),
        if (title.length > 1) Text('${title.skip(1).join(' · ')}¦', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontSize: 19, height: 1.25, color: nc.heading)),
        const SizedBox(height: 7),
        for (final i in n.items) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(margin: const EdgeInsets.only(top: 7), width: 8, height: 8, decoration: const BoxDecoration(color: NohutStyle.gold, shape: BoxShape.circle)),
          const SizedBox(width: 10),
          Expanded(child: Text(i, style: TextStyle(fontSize: 15.5, height: 1.4, color: nc.ink))),
        ])),
      ]);
    }
    return Material(key: const ValueKey('news-popup'), color: Colors.black54, child: SafeArea(minimum: const EdgeInsets.all(18), child: Center(child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 440, maxHeight: MediaQuery.sizeOf(context).height * .8),
      child: Material(color: nc.card, borderRadius: BorderRadius.circular(22), clipBehavior: Clip.antiAlias, child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(color: nc.brandPanel, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16), child: Row(children: [
            Container(width: 46, height: 46, decoration: BoxDecoration(color: weekGold, borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.auto_awesome, color: Color(0xff123e30), size: 25)),
            const SizedBox(width: 13),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Uygulama güncellendi', style: TextStyle(fontFamily: 'Bree', fontFamilyFallback: ['Marhey'], fontSize: 21, height: 1.25, color: Colors.white)),
              const Text('Bu sürümde yeni olanlar', style: TextStyle(fontSize: 14, color: weekSoft)),
            ])),
          ])),
          Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(18, 16, 18, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, n) in news.indexed) ...[if (i > 0) Padding(padding: const EdgeInsets.only(top: 4, bottom: 12), child: Divider(height: 1, color: nc.outline)), part(n)],
          ]))),
          Padding(padding: const EdgeInsets.fromLTRB(18, 8, 18, 16), child: FilledButton(key: const ValueKey('news-ok'), onPressed: onClose,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)), child: const Text('Tamam'))),
        ]))))));
  }
}
