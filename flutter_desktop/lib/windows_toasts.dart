/// Notifications of Windows itself (owner 2026-12-22): the same events as the
/// bell, shown by Windows even while the POS is minimised or behind another
/// program. The native side is windows/runner/windows_toasts.cpp; Windows'
/// own settings (Rahatsız Etmeyin, app switched off) always win.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'notification_events.dart';
import 'pos_logic.dart';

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

/// The toast: title, what happened, and every further line in a group, so
/// Windows shows all of them when it is opened. [open] is a notification
/// category; a click brings the POS to the front on that page.
String windowsToastXml({required String title, String body = '', String open = '',
    String source = '', bool urgent = false, bool silent = true}) {
  final lines = [for (final l in body.split('\n')) if (l.trim().isNotEmpty) l.trim()];
  final first = lines.take(1), rest = lines.skip(1).take(12).toList();
  String text(String value, [String style = '']) => '<text$style>${_xml(value)}</text>';
  final more = [for (final l in rest) text(l, ' hint-style="captionSubtle" hint-wrap="true"')].join();
  return '<toast launch="${_xml('open=$open')}"${urgent ? ' scenario="reminder"' : ''}>'
    '<visual><binding template="ToastGeneric">'
    '${text(title)}${first.map(text).join()}'
    '${more.isEmpty ? '' : '<group><subgroup>$more</subgroup></group>'}'
    '${source.isEmpty ? '' : '<text placement="attribution">${_xml(source)}</text>'}'
    '</binding></visual>'
    '<actions><action content="Aç" arguments="${_xml('open=$open')}"/>'
    '<action content="Kapat" activationType="system" arguments="dismiss"/></actions>'
    '${silent ? '<audio silent="true"/>' : ''}'
    '</toast>';
}

/// Categories with their own sound in the POS; the toast stays silent then.
const _sounded = {'order.table', 'order.pickup', 'order.platform', 'review', 'reservation'};

class WindowsToasts {
  WindowsToasts({this.onOpen, MethodChannel? channel, bool? supported})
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
  Set<String>? _known;

  /// Shows one toast. Null when Windows took it, otherwise why not.
  Future<String?> show({required String title, String body = '', String open = '', String tag = '',
      bool urgent = false, bool silent = true}) async {
    if (!supported) return 'Bu bilgisayar Windows değil.';
    try {
      final answer = await _channel.invokeMethod<String>('show', {
        'xml': windowsToastXml(title: title, body: body, open: open, urgent: urgent, silent: silent,
          source: notificationCategories[open]?.label ?? ''),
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
    if (!supported) return;
    final fresh = takeNew(state['notifications'] as List?);
    if (fresh.isEmpty || !windowsToastsOn(state)) return;
    // Coming back online can bring many at once: one toast says so.
    if (fresh.length > 4) {
      await show(title: '${fresh.length} yeni bildirim', open: 'all', tag: 'many',
        body: [for (final r in fresh.reversed.take(8)) '${r['title']}'].join('\n'));
      return;
    }
    for (final r in fresh) {
      final category = '${r['category']}';
      await show(title: '${r['title']}', body: '${r['body'] ?? ''}', open: category,
        tag: '${r['eventId']}', urgent: r['severity'] == 'high' && category != 'order.platform',
        silent: _sounded.contains(category));
    }
  }
}
