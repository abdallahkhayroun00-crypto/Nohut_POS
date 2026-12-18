import 'dart:async';

import 'package:flutter/material.dart';

import 'brand.dart';
import 'google_business.dart';
import 'ledger_ui.dart';
import 'order_reporting.dart';
import 'review_display.dart';
import 'compact_review_card.dart';
import 'pos_logic.dart';
import 'trendyol_go_ui.dart' show openExternalPage;

enum _Section {
  reviews('Yorumlar'),
  performance('Performans'),
  search('Arama terimleri'),
  profile('Profil'),
  menu('Menü'),
  media('Fotoğraflar'),
  posts('Gönderiler'),
  notifications('Bildirimler'),
  permissions('İzinler');

  const _Section(this.label);
  final String label;
}

class GoogleBusinessPanel extends StatefulWidget {
  const GoogleBusinessPanel({super.key, required this.google});
  final GoogleBusiness google;

  @override
  State<GoogleBusinessPanel> createState() => _GoogleBusinessPanelState();
}

class _GoogleBusinessPanelState extends State<GoogleBusinessPanel> {
  _Section section = _Section.reviews;
  Json? data;
  bool busy = false, onlyUnanswered = false, starsOnly = false;
  String? error;
  int _generation = 0;

  GoogleBusiness get google => widget.google;

  @override
  void initState() {
    super.initState();
    google.addListener(_connectionChanged);
    if (google.connected) unawaited(_load());
  }

  @override
  void dispose() {
    google.removeListener(_connectionChanged);
    super.dispose();
  }

  void _connectionChanged() {
    setState(() {
      data = null;
      error = null;
    });
    if (google.connected) unawaited(_load());
  }

  Future<void> _load({bool more = false}) async {
    final id = ++_generation;
    final token = more ? (data?['nextPageToken'] as String?) : null;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final received = await switch (section) {
        _Section.reviews => google.reviews(pageToken: token),
        _Section.performance => google.performance(),
        _Section.search => google.searchTerms(),
        _Section.profile => google.profile(),
        _Section.menu => google.menu(),
        _Section.media => google.media(),
        _Section.posts => google.posts(),
        _Section.notifications => google.notifications(),
        _Section.permissions => google.permissions(),
      };
      if (!mounted || id != _generation) return;
      if (section == _Section.reviews && more) {
        final rows = asMaps(received['reviews']);
        received['reviews'] = {
          for (final row in [...asMaps(data?['reviews']), ...rows])
            row['reviewId']: row,
        }.values.toList();
      }
      setState(() => data = received);
    } catch (e) {
      if (mounted && id == _generation)
        setState(() => error = _errorMessage(e));
    } finally {
      if (mounted && id == _generation) setState(() => busy = false);
    }
  }

  String _errorMessage(Object e) => e is FormatException && e.source == null
      ? e.message
      : 'Google bağlantısı tamamlanamadı. Bağlantıyı kontrol edip tekrar deneyin.';

  Future<void> _connect() async {
    final values = await showDialog<List<String>>(
      context: context,
      builder: (_) => const _GoogleConfigDialog(),
    );
    if (values == null || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await google.connect(
        clientId: values[0],
        clientSecret: values[1],
        account: values[2],
        location: values[3],
        openBrowser: (url) async {
          if (!mounted || !await openExternalPage(context, '$url')) {
            throw const FormatException(
              'Google yetkilendirmesi için tarayıcı açılamadı.',
            );
          }
        },
      );
    } catch (e) {
      if (mounted) setState(() => error = _errorMessage(e));
    } finally {
      if (mounted && !google.connected) setState(() => busy = false);
    }
  }

  Future<void> _disconnect() async {
    try {
      await google.disconnect();
    } catch (e) {
      if (mounted) setState(() => error = _errorMessage(e));
    }
  }

  Future<void> _reply(Json review) async {
    final existing = _map(review['reviewReply']);
    final comment = await showDialog<String>(
      context: context,
      builder: (_) =>
          _GoogleReplyDialog(existing: '${existing['comment'] ?? ''}'),
    );
    if (comment == null || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final sent = await google.reply('${review['reviewId']}', comment);
      if (!mounted) return;
      final rows = asMaps(data?['reviews']);
      setState(
        () => data = {
          ...?data,
          'reviews': [
            for (final row in rows)
              if (row['reviewId'] == review['reviewId'])
                {...row, 'reviewReply': sent}
              else
                row,
          ],
        },
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Google yanıtı yayınlandı.')),
      );
    } catch (e) {
      if (mounted) setState(() => error = _errorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  static Json _map(Object? value) =>
      value is Map ? value.cast<String, dynamic>() : {};

  static const _sectionNotes = {
    _Section.reviews: 'Google Maps yorumları, puanlar ve herkese açık yanıtlar',
    _Section.performance: 'Son 30 gün: Maps ve Arama gösterimleri, arama, web ve yol tarifi tıklamaları',
    _Section.search: 'İşletmenizi bulduran arama terimleri (geçen ay, ilk 25)',
    _Section.profile: 'Ad, adres, telefon, web sitesi ve çalışma saatleri',
    _Section.menu: 'Google’daki menü bölümleri ve ürün sayıları',
    _Section.media: 'Yüklenen fotoğraflar ve tarihleri',
    _Section.posts: 'İşletme gönderileri',
    _Section.notifications: 'Yeni yorum uyarıları (POS açıkken 5 dakikada bir)',
    _Section.permissions: 'Profile erişimi olan Google hesapları ve rolleri',
  };

  Widget _connectionSheet() => LedgerSheet(child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LedgerHead(
        kicker: 'Google İşletme Profili · Bağlantı',
        title: google.connected
            ? 'Google hesabı bağlı'
            : 'Google hesabı bağlı değil',
        subtitle: google.connected ? null
            : 'Bağlanmak için Google Business Profile API proje onayı ve '
              'işletme hesabı yetkisi gerekir.',
        size: 22,
        trailing: LedgerStatus(google.connected ? 'Bağlı' : 'Bağlı değil',
          google.connected ? Ledger.credit : Ledger.amber),
      ),
      if (google.loadError case final message?) ...[
        const SizedBox(height: 10),
        LedgerNote(message, color: Ledger.debit),
      ],
      const SizedBox(height: 14),
      Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          if (google.connected)
            OutlinedButton(
              onPressed: busy ? null : _disconnect,
              child: const Text('Bağlantıyı Kaldır'),
            )
          else
            FilledButton(
              onPressed: busy ? null : _connect,
              child: const Text('Google Hesabını Bağla'),
            ),
          TextButton.icon(
            onPressed: () =>
                openExternalPage(context, GoogleBusiness.managerUrl),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('İşletme Paneli'),
          ),
          TextButton.icon(
            onPressed: () =>
                openExternalPage(context, GoogleBusiness.mapsUrl),
            icon: const Icon(Icons.place_outlined, size: 16),
            label: const Text('Google Maps'),
          ),
        ],
      ),
    ],
  ));

  Widget _setupSteps() => LedgerSheet(
    key: const ValueKey('google-not-connected-hint'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LedgerHead(kicker: 'Bağlantı adımları',
          title: '${section.label} · bağlantı bekleniyor', size: 19,
          subtitle: 'Hesap bağlandıktan sonra ${section.label.toLowerCase()} burada görünür. '
            'Bağlanana kadar hiçbir veri gösterilmez.'),
        const SizedBox(height: 6),
        for (final (i, (title, note)) in const [
          ('Google Cloud projesi', 'Business Profile API erişimi Google tarafından onaylanmış olmalı.'),
          ('Masaüstü OAuth bilgileri', 'Client ID ve Client Secret bu bilgisayarda şifreli saklanır.'),
          ('Hesap ve Konum ID', 'İşletme Paneli’ndeki hesap ve konum numaraları.'),
          ('Tarayıcıda izin', '“Google Hesabını Bağla” tarayıcıyı açar; izin verdikten sonra veriler gelir.'),
        ].indexed)
          LedgerLine(
            leading: SizedBox(width: 26, child: Text('${i + 1}',
              style: Ledger.figure(20, color: Ledger.kicker))),
            label: title, note: note, rule: i < 3),
      ],
    ),
  );

  Widget _contents() => LedgerSheet(child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('BAĞLANINCA BU SAYFADA', style: Ledger.caps),
      const SizedBox(height: 4),
      for (final (i, s) in _Section.values.indexed)
        LedgerLine(label: s.label, note: _sectionNotes[s],
          strong: s == section, rule: i < _Section.values.length - 1),
    ],
  ));

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _connectionSheet(),
      const SizedBox(height: 18),
      LedgerTabs(
        tabs: [for (final s in _Section.values) s.label],
        selected: section.label,
        keyPrefix: 'google-tab-',
        onSelect: (label) {
          if (busy) return;
          final option = _Section.values.firstWhere((s) => s.label == label);
          if (section == option) return;
          setState(() {
            section = option;
            data = null;
            error = null;
          });
          if (google.connected) unawaited(_load());
        },
      ),
      if (busy) const LinearProgressIndicator(minHeight: 2),
      if (error case final message?)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: LedgerNote(message, color: Ledger.debit),
        ),
      const SizedBox(height: 18),
      if (!google.connected)
        LayoutBuilder(builder: (context, box) => box.maxWidth >= 960
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 5, child: _setupSteps()),
              const SizedBox(width: 18),
              Expanded(flex: 4, child: _contents()),
            ])
          : Column(children: [_setupSteps(), const SizedBox(height: 18), _contents()])),
      if (google.connected)
        LedgerSheet(child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LedgerHead(
              kicker: 'Google İşletme Profili',
              title: section.label,
              subtitle: _sectionNotes[section],
              size: 20,
              trailing: TextButton.icon(
                onPressed: busy ? null : _load,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Yenile'),
              ),
            ),
            const SizedBox(height: 6),
            if (data case final current?) ..._content(current),
          ],
        )),
    ],
  );

  List<Widget> _content(Json current) => switch (section) {
    _Section.reviews => _reviews(current),
    _Section.performance => [
      const Padding(padding: EdgeInsets.only(top: 6),
        child: Text('SON 30 TAMAMLANAN GÜN', style: Ledger.caps)),
      ..._performance(current),
    ],
    _Section.search => [
      const Padding(padding: EdgeInsets.only(top: 6),
        child: Text('GEÇEN TAKVİM AYI · İLK 25 SONUÇ', style: Ledger.caps)),
      ..._items(
        current,
        'searchKeywordsCounts',
        (row) => (
          '${row['searchKeyword']}',
          _impressions(_map(row['insightsValue'])),
        ),
        figure: true,
      ),
    ],
    _Section.profile => [
      LedgerLine(
        label: '${current['title'] ?? 'İşletme'}', strong: true,
        note: [
          _map(current['storefrontAddress'])['locality'],
          _map(current['phoneNumbers'])['primaryPhone'],
          current['websiteUri'],
        ].whereType<String>().join(' · '),
      ),
      ..._items(
        _map(current['regularHours']),
        'periods',
        (row) => (
          '${row['openDay']} · ${_clock(row['openTime'])}',
          'Kapanış · ${row['closeDay']} ${_clock(row['closeTime'])}',
        ),
      ),
    ],
    _Section.menu => _items(
      current,
      'menus',
      (row) => (
        _label(row['labels'], 'Menü'),
        asMaps(row['sections'])
            .map(
              (entry) =>
                  '${_label(entry['labels'], 'Bölüm')} · ${asMaps(entry['items']).length} ürün',
            )
            .join('\n'),
      ),
    ),
    _Section.media => _items(
      current,
      'mediaItems',
      (row) => (
        '${_map(row['locationAssociation'])['category'] ?? row['mediaFormat'] ?? 'Fotoğraf'}',
        istanbulStamp(row['createTime']),
      ),
    ),
    _Section.posts => _items(
      current,
      'localPosts',
      (row) =>
          ('${row['summary'] ?? 'Gönderi'}', istanbulStamp(row['createTime'])),
    ),
    _Section.notifications => [
      LedgerLine(
        label: current['pubsubTopic'] == null
            ? 'Google Pub/Sub konusu ayarlanmadı'
            : 'Google Pub/Sub konusu bağlı',
        note: (current['notificationTypes'] as List? ?? []).join(', '),
      ),
      const LedgerLine(
        label: 'Yorum uyarıları',
        note: 'POS açıkken beş dakikada bir yeni yorumlar kontrol edilir.',
        rule: false,
      ),
    ],
    _Section.permissions => _items(
      current,
      'admins',
      (row) => (
        '${row['admin'] ?? row['account'] ?? 'Google hesabı'}',
        '${row['role'] ?? ''}${row['pendingInvitation'] == true ? ' · Davet bekliyor' : ''}',
      ),
    ),
  };

  String _label(Object? value, String fallback) =>
      '${asMaps(value).firstOrNull?['displayName'] ?? fallback}';
  String _clock(Object? value) => [
    for (final key in ['hours', 'minutes'])
      '${_map(value)[key] ?? 0}'.padLeft(2, '0'),
  ].join(':');
  String _impressions(Json row) => row['value'] != null
      ? '${row['value']} gösterim'
      : row['threshold'] != null
      ? '${row['threshold']} altında'
      : '—';

  List<Widget> _performance(Json current) {
    const names = {
      'BUSINESS_IMPRESSIONS_MOBILE_MAPS': 'Maps · Mobil',
      'BUSINESS_IMPRESSIONS_DESKTOP_MAPS': 'Maps · Masaüstü',
      'BUSINESS_IMPRESSIONS_MOBILE_SEARCH': 'Arama · Mobil',
      'BUSINESS_IMPRESSIONS_DESKTOP_SEARCH': 'Arama · Masaüstü',
      'CALL_CLICKS': 'Arama düğmesi tıklaması',
      'WEBSITE_CLICKS': 'Web sitesi tıklaması',
      'BUSINESS_DIRECTION_REQUESTS': 'Yol tarifi isteği',
    };
    final rows = [
      for (final group in asMaps(current['multiDailyMetricTimeSeries']))
        ...asMaps(group['dailyMetricTimeSeries']),
    ];
    return _items(
      {'metrics': rows},
      'metrics',
      (row) => (
        names[row['dailyMetric']] ?? '${row['dailyMetric']}',
        '${asMaps(_map(row['timeSeries'])['datedValues']).fold(0, (total, day) => total + (int.tryParse('${day['value']}') ?? 0))}',
      ),
      figure: true,
    );
  }

  /// Rows as ledger lines; [figure] puts the second field on the right as a
  /// number instead of under the title as a note.
  List<Widget> _items(
    Json current,
    String key,
    (String, String) Function(Json) fields, {
    bool figure = false,
  }) {
    final rows = asMaps(current[key]);
    final mapped = rows.map(fields).toList();
    return [
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 22),
          child: Text('Gösterilecek kayıt yok.', textAlign: TextAlign.center,
            style: Ledger.small.copyWith(fontStyle: FontStyle.italic)),
        ),
      for (final (i, (title, subtitle)) in mapped.indexed)
        LedgerLine(
          label: title,
          note: figure || subtitle.isEmpty ? null : subtitle,
          amount: figure ? subtitle : null,
          rule: i < mapped.length - 1,
        ),
    ];
  }

  List<Widget> _reviews(Json current) {
    final rows = asMaps(current['reviews'])
        .where((row) => (!onlyUnanswered || row['reviewReply'] == null) &&
            (!starsOnly ||
                (row['comment'] ?? '').toString().trim().isEmpty))
        .toList()
      ..sort((a, b) {
        // Newest reviews first, regardless of reply/update time.
        final left = reviewDate(a['createTime'] ?? a['updateTime']);
        final right = reviewDate(b['createTime'] ?? b['updateTime']);
        if (left == null) return right == null ? 0 : 1;
        if (right == null) return -1;
        return right.compareTo(left);
      });
    const stars = {'ONE': 1, 'TWO': 2, 'THREE': 3, 'FOUR': 4, 'FIVE': 5};
    final average = num.tryParse('${current['averageRating'] ?? ''}');
    Widget toggle(String label, bool on, ValueChanged<bool> onChanged) => InkWell(
      onTap: () => onChanged(!on),
      child: Container(
        padding: const EdgeInsets.fromLTRB(0, 6, 0, 4),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(
          color: on ? NohutBrand.green : Colors.transparent, width: 2))),
        child: Text(label, style: TextStyle(fontFamily: NohutBrand.bodyFont,
          fontSize: 14, color: on ? NohutBrand.green : Ledger.muted,
          fontWeight: on ? FontWeight.w700 : FontWeight.w400)),
      ),
    );
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(average == null ? '—' : average.toStringAsFixed(1),
            style: Ledger.figure(44, color: NohutBrand.green)),
          const SizedBox(width: 12),
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              LedgerStars(average?.toDouble(), size: 16),
              const SizedBox(height: 3),
              Text('${current['averageRating'] ?? '—'} / 5 · '
                '${current['totalReviewCount'] ?? 0} yorum', style: Ledger.small),
            ]),
          ),
          const Spacer(),
          Wrap(spacing: 18, children: [
            toggle('Yanıtsız', onlyUnanswered,
              (value) => setState(() => onlyUnanswered = value)),
            toggle('Sadece puan', starsOnly,
              (value) => setState(() => starsOnly = value)),
          ]),
        ],
      ),
      const SizedBox(height: 12),
      Container(height: 1, color: Ledger.ink),
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text('Gösterilecek yorum yok.', textAlign: TextAlign.center,
            style: Ledger.small.copyWith(fontStyle: FontStyle.italic)),
        ),
      for (final row in rows)
        CompactReviewCard(
          key: ValueKey('google-review-' +
              (row['reviewId'] ?? row['name'] ?? '').toString()),
          platform: 'Google Maps',
          score: stars[row['starRating']],
          customerName: _map(row['reviewer'])['displayName']?.toString(),
          dateLabel: reviewDateText(
                row['createTime'] ?? row['updateTime']) +
              ' · ' + reviewRelativeAge(
                row['createTime'] ?? row['updateTime']),
          comment: row['comment'] is String
              ? row['comment'] as String : null,
          answerText: _map(row['reviewReply'])['comment']?.toString(),
          answerStatus: row['reviewReply'] == null
              ? null : 'Yanıtlandı',
          replyBusy: busy,
          onReply: busy ? null : () => _reply(row),
          replyLabel: row['reviewReply'] == null
              ? 'Yanıtla' : 'Yanıtı Düzenle',
        ),
      if (current['nextPageToken'] case final String token
          when token.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: busy ? null : () => _load(more: true),
            child: const Text('Daha Fazla Yorum'),
          ),
        ),
    ];
  }
}

class _GoogleConfigDialog extends StatefulWidget {
  const _GoogleConfigDialog();
  @override
  State<_GoogleConfigDialog> createState() => _GoogleConfigDialogState();
}

class _GoogleConfigDialogState extends State<_GoogleConfigDialog> {
  final fields = List.generate(4, (_) => TextEditingController());
  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Google İşletme Profili bağlantısı'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, label) in [
              'Masaüstü OAuth Client ID',
              'OAuth Client Secret',
              'Hesap ID',
              'Konum ID',
            ].indexed)
              TextField(
                controller: fields[i],
                obscureText: i == 1,
                keyboardType: i >= 2
                    ? TextInputType.number
                    : TextInputType.text,
                decoration: InputDecoration(labelText: label),
                autocorrect: false,
                enableSuggestions: false,
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, fields.map((f) => f.text.trim()).toList()),
        child: const Text('Google ile Devam Et'),
      ),
    ],
  );
}

class _GoogleReplyDialog extends StatefulWidget {
  const _GoogleReplyDialog({required this.existing});
  final String existing;
  @override
  State<_GoogleReplyDialog> createState() => _GoogleReplyDialogState();
}

class _GoogleReplyDialogState extends State<_GoogleReplyDialog> {
  late final reply = TextEditingController(text: widget.existing);
  @override
  void dispose() {
    reply.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Google yorumu için herkese açık yanıt'),
    content: SizedBox(
      width: 460,
      child: TextField(
        controller: reply,
        autofocus: true,
        minLines: 3,
        maxLines: 7,
        decoration: const InputDecoration(labelText: 'Yanıtınız'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: () {
          if (reply.text.trim().isNotEmpty)
            Navigator.pop(context, reply.text.trim());
        },
        child: const Text('Yanıtı Google’da Yayınla'),
      ),
    ],
  );
}
