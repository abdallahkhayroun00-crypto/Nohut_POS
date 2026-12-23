/// Notifications of Windows itself (owner 2026-12-22): the same events as the
/// bell, shown by Windows even while the POS is minimised or behind another
/// program. The native side is windows/runner/windows_toasts.cpp; Windows'
/// own settings (Rahatsız Etmeyin, app switched off) always win.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'notification_events.dart';
import 'pos_logic.dart';
import 'pos_notices.dart';

const windowsToastsSettingKey = 'windowsToasts';

bool windowsToastsOn(Map state) {
  final s = state['settings'];
  return s is! Map || s[windowsToastsSettingKey] != false;
}

String _xml(String text) => text
    // Control characters are not allowed in XML 1.0 and would reject it all.
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]'), '')
    .replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;').replaceAll("'", '&apos;');

String _cut(String text, int max) {
  if (text.length <= max) return text;
  final space = text.lastIndexOf(' ', max);
  return '${text.substring(0, space > max ~/ 2 ? space : max)}…';
}

/// The few lines Windows shows; the card in the POS has everything. An order
/// becomes: the products, the notes, the total.
List<String> windowsToastLines(String body) {
  final lines = [for (final l in body.split('\n')) if (l.trim().isNotEmpty) l.trim()];
  final notes = [for (final l in lines) if (l.startsWith('Not: ') || l.startsWith('Müşteri notu: ')) l];
  final total = lines.where((l) => l.startsWith('Toplam ')).lastOrNull;
  final main = StringBuffer();
  for (final l in lines) {
    if (l == total || notes.contains(l)) continue;
    if (main.isEmpty) { main.write(l); continue; }
    main.write(l.startsWith('– ') ? ' (${l.substring(2)})' : ' · $l');
  }
  return [
    if (main.isNotEmpty) _cut('$main', 120),
    if (notes.isNotEmpty) _cut(notes.join(' · '), 100),
    if (total != null) total,
  ];
}

/// The picture beside the text, from the installed files. Null elsewhere.
String? windowsToastPicture(String open) {
  if (kIsWeb || !Platform.isWindows) return null;
  final file = File([File(Platform.resolvedExecutable).parent.path, 'data', 'flutter_assets', 'assets',
    'notifications', '${noticeLook(open).name}.png'].join(Platform.pathSeparator));
  return file.existsSync() ? file.absolute.uri.toString() : null;
}

/// Light on purpose (owner 2026-12-22): picture, title and at most three
/// short lines, no buttons. A click on it brings the POS to the front on the
/// page of [open], a notification category. An [urgent] one stays longer.
String windowsToastXml({required String title, String body = '', String open = '',
    String? picture, bool urgent = false, bool silent = true}) =>
  '<toast launch="${_xml('open=$open')}"${urgent ? ' duration="long"' : ''}>'
    '<visual><binding template="ToastGeneric">'
    '${picture == null ? '' : '<image placement="appLogoOverride" src="${_xml(picture)}"/>'}'
    '<text hint-maxLines="1">${_xml(title)}</text>'
    '${[for (final l in windowsToastLines(body)) '<text>${_xml(l)}</text>'].join()}'
    '</binding></visual>'
    '${silent ? '<audio silent="true"/>' : ''}'
    '</toast>';

/// Categories with their own sound in the POS; the toast stays silent then.
const _sounded = {'order.table', 'order.pickup', 'order.platform', 'review', 'reservation'};

class WindowsToasts {
  WindowsToasts({this.onOpen, this.onNotice, MethodChannel? channel, bool? supported})
      : _channel = channel ?? const MethodChannel('nohut/windows_toasts'),
        supported = supported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    if (this.supported) {
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'opened') return;
        final args = '${call.arguments ?? ''}';
        if (args.startsWith('open=')) onOpen?.call(args.substring(5));
      });
    }
  }

  final MethodChannel _channel;
  final bool supported;
  final ValueChanged<String>? onOpen;

  /// The same events for the card inside the POS, also when Windows shows none.
  final ValueChanged<PosNotice>? onNotice;
  Set<String>? _known;

  /// Shows one toast. Null when Windows took it, otherwise why not.
  Future<String?> show({required String title, String body = '', String open = '', String tag = '',
      bool urgent = false, bool silent = true}) async {
    if (!supported) return 'Bu bilgisayar Windows değil.';
    try {
      final answer = await _channel.invokeMethod<String>('show', {
        'xml': windowsToastXml(title: title, body: body, open: open, urgent: urgent, silent: silent,
          picture: windowsToastPicture(open)),
        // Windows accepts at most 64 characters.
        'tag': tag.length <= 64 ? tag : tag.substring(tag.length - 64),
      });
      return answer == 'ok' ? null : answer ?? 'Windows cevap vermedi.';
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    } on MissingPluginException {
      return 'Bu kurulum Windows bildirimlerini desteklemiyor.';
    }
  }

  /// enabled | app | user | policy | unknown | unsupported
  Future<String> status() async {
    if (!supported) return 'unsupported';
    try {
      return await _channel.invokeMethod<String>('status') ?? 'unknown';
    } on PlatformException {
      return 'unknown';
    } on MissingPluginException {
      return 'unsupported';
    }
  }

  Future<void> openWindowsSettings() async {
    try { await _channel.invokeMethod<void>('openSettings'); }
    on PlatformException { /* nothing to open */ }
    on MissingPluginException { /* nothing to open */ }
  }

  /// The history rows Windows has not been told about. The first call only
  /// learns what is there: a restart never repeats yesterday's events.
  @visibleForTesting
  List<Json> takeNew(List? rows) {
    final all = asMaps(rows), known = _known;
    _known = {for (final r in all) '${r['eventId']}'};
    if (known == null) return const [];
    return [
      for (final r in all)
        if (!known.contains('${r['eventId']}') && r['read'] != true && r['windows'] != 'dismissed' &&
            (notificationCategories['${r['category']}']?.clients.contains('windows') ?? false)) r,
    ];
  }

  /// Call after the notification history was written.
  Future<void> sync(Json state) async {
    final fresh = takeNew(state['notifications'] as List?), windows = supported && windowsToastsOn(state);
    if (fresh.isEmpty) return;
    // Coming back online can bring many at once: one says so.
    if (fresh.length > 4) {
      final title = '${fresh.length} yeni bildirim', body = [for (final r in fresh.reversed.take(8)) '${r['title']}'].join('\n');
      onNotice?.call(PosNotice(id: 'many', title: title, body: body, open: 'all'));
      if (windows) await show(title: title, open: 'all', tag: 'many', body: 'Ayrıntılar programda.');
      return;
    }
    for (final r in fresh) {
      final category = '${r['category']}', title = '${r['title']}', body = '${r['body'] ?? ''}';
      final isReturn = '${r['eventId']}'.startsWith('tgo:return:');
      final urgent = r['severity'] == 'high' && (category != 'order.platform' || isReturn);
      if (!hasOwnPopup(r)) onNotice?.call(PosNotice(id: '${r['eventId']}', title: title, body: body, open: category, urgent: urgent));
      if (windows) await show(title: title, body: body, open: category, tag: '${r['eventId']}', urgent: urgent, silent: _sounded.contains(category) && !isReturn);
    }
  }
}
