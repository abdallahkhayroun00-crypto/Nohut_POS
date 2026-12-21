/// Year-round reservation rules shared by Windows (authority), Android and
/// tests. Pure Dart: no Flutter, no database, no clock of its own.
///
/// Spec: docs/reservations/NOHUT_RESERVATION_MASTER_SPEC.md (§2, §3.2, §3.3,
/// §6.3, §7, §8.2). Nothing here is an owner-approved number: every capacity,
/// hour and duration comes from [ReservationSettings], which the Windows POS
/// stores and versions. Tables without a verified seat count are never offered
/// online.
library;

// ---------------------------------------------------------------------------
// Errors (spec §8.3 structured error codes)
// ---------------------------------------------------------------------------

enum ReservationErrorCode {
  stale,
  conflict,
  invalidCapacity,
  invalidArrangement,
  closedSlot,
  outsideHorizon,
  tooSoon,
  partySize,
  onlineQuota,
  onlineDisabled,
  unverifiedCapacity,
  expiredHold,
  unauthorized,
  invalidTransition,
  invalidContact,
  productChanged,
  syncPending,
}

const reservationErrorText = <ReservationErrorCode, String>{
  ReservationErrorCode.stale:
      'Bilgiler değişti. Lütfen güncel durumu yükleyip tekrar deneyin.',
  ReservationErrorCode.conflict: 'Seçilen masa bu saat için artık müsait değil.',
  ReservationErrorCode.invalidCapacity:
      'Seçilen masalar bu kişi sayısı için uygun değil.',
  ReservationErrorCode.invalidArrangement:
      'Bu masalar birlikte rezerve edilemez.',
  ReservationErrorCode.closedSlot: 'Bu saat rezervasyona kapalı.',
  ReservationErrorCode.outsideHorizon: 'Bu tarih için henüz rezervasyon alınmıyor.',
  ReservationErrorCode.tooSoon: 'Bu saat için rezervasyon süresi geçti.',
  ReservationErrorCode.partySize: 'Kişi sayısı izin verilen aralıkta değil.',
  ReservationErrorCode.onlineQuota:
      'Bu saat için online rezervasyon kontenjanı doldu.',
  ReservationErrorCode.onlineDisabled: 'Online rezervasyon şu an kapalı.',
  ReservationErrorCode.unverifiedCapacity:
      'Masa kapasitesi henüz doğrulanmadı.',
  ReservationErrorCode.expiredHold: 'Geçici ayırma süresi doldu.',
  ReservationErrorCode.unauthorized: 'Bu işlem için yetkiniz yok.',
  ReservationErrorCode.invalidTransition: 'Bu durumda bu işlem yapılamaz.',
  ReservationErrorCode.invalidContact: 'Ad soyad ve telefon numarasını kontrol edin.',
  ReservationErrorCode.productChanged:
      'Menüdeki bir ürün veya fiyat değişti. Lütfen ön siparişi kontrol edin.',
  ReservationErrorCode.syncPending:
      'Rezervasyon sistemi şu an doğrulama yapamıyor. Talebiniz beklemede.',
};

class ReservationException implements Exception {
  final ReservationErrorCode code;
  final List<int> tables;
  const ReservationException(this.code, {this.tables = const []});
  String get message => reservationErrorText[code]!;
  @override
  String toString() => 'ReservationException(${code.name}, $tables)';
}

// ---------------------------------------------------------------------------
// Settings (spec §7) — all configurable, versioned by the authority
// ---------------------------------------------------------------------------

/// A daily booking window in local service time. Minutes after midnight.
/// [lastStart] is the last bookable start (inclusive).
class ServiceWindow {
  final int firstStart;
  final int lastStart;
  final String label;
  const ServiceWindow(this.firstStart, this.lastStart, {this.label = ''});
  Map<String, Object?> toJson() =>
      {'firstStart': firstStart, 'lastStart': lastStart, 'label': label};
  static ServiceWindow fromJson(Map<String, Object?> j) => ServiceWindow(
      j['firstStart'] as int, j['lastStart'] as int,
      label: (j['label'] as String?) ?? '');
}

/// A date-specific override (holiday closure, Ramadan iftar session, event).
class SpecialDate {
  final String date; // YYYY-MM-DD local
  final bool closed;
  final List<ServiceWindow>? windows;
  final String note;
  const SpecialDate(this.date,
      {this.closed = false, this.windows, this.note = ''});
  Map<String, Object?> toJson() => {
        'date': date,
        'closed': closed,
        if (windows != null) 'windows': [for (final w in windows!) w.toJson()],
        'note': note,
      };
  static SpecialDate fromJson(Map<String, Object?> j) => SpecialDate(
        j['date'] as String,
        closed: j['closed'] == true,
        windows: (j['windows'] as List?)
            ?.map((w) => ServiceWindow.fromJson((w as Map).cast()))
            .toList(),
        note: (j['note'] as String?) ?? '',
      );
}

class TableSpec {
  final int id;

  /// Physically verified seats. `null` = not verified -> never online.
  final int? seats;
  final bool onlineVisible;
  const TableSpec(this.id, {this.seats, this.onlineVisible = true});
  Map<String, Object?> toJson() =>
      {'id': id, 'seats': seats, 'onlineVisible': onlineVisible};
  static TableSpec fromJson(Map<String, Object?> j) => TableSpec(j['id'] as int,
      seats: j['seats'] as int?, onlineVisible: j['onlineVisible'] != false);
}

/// Staff-approved multi-table option. [physicalMerge] means the tables are
/// moved together (approved arrangement); otherwise they are separate seating
/// for one group and the customer must consent to that explicitly.
class TableCombination {
  final List<int> tables; // sorted, >= 2
  final int seats;
  final bool physicalMerge;
  final bool onlineVisible;
  TableCombination(List<int> tables, this.seats,
      {this.physicalMerge = true, this.onlineVisible = true})
      : tables = List.unmodifiable([...tables]..sort());
  String get key => tables.join('+');
  Map<String, Object?> toJson() => {
        'tables': tables,
        'seats': seats,
        'physicalMerge': physicalMerge,
        'onlineVisible': onlineVisible,
      };
  static TableCombination fromJson(Map<String, Object?> j) => TableCombination(
        (j['tables'] as List).cast<int>(),
        j['seats'] as int,
        physicalMerge: j['physicalMerge'] != false,
        onlineVisible: j['onlineVisible'] != false,
      );
}

class ReservationSettings {
  final int version;
  final bool onlineEnabled;

  /// Fixed offset of service time from UTC. Türkiye uses UTC+3 all year
  /// (no DST since 2016); kept configurable instead of assumed in code.
  final int utcOffsetMinutes;

  /// Weekly windows keyed by ISO weekday (1 = Pazartesi ... 7 = Pazar).
  /// A missing/empty weekday is closed.
  final Map<int, List<ServiceWindow>> weekly;
  final List<SpecialDate> specialDates;
  final int slotStepMinutes;
  final int durationMinutes;
  final int bufferMinutes;
  final int horizonDays;
  final int leadMinutes;
  final int holdMinutes;
  final int lateGraceMinutes;
  final int minParty;
  final int maxParty;

  /// Share (0-100) of online-visible tables that the website may claim in one
  /// interval. The rest stays for walk-ins. Staff bookings ignore the quota.
  final int onlineTablePercent;
  final bool allowMultiTable;
  final bool allowSeparateSeating;
  final List<TableSpec> tables;
  final List<TableCombination> combinations;

  const ReservationSettings({
    required this.version,
    required this.weekly,
    required this.tables,
    this.combinations = const [],
    this.specialDates = const [],
    this.onlineEnabled = false,
    this.utcOffsetMinutes = 180,
    this.slotStepMinutes = 30,
    this.durationMinutes = 90,
    this.bufferMinutes = 0,
    this.horizonDays = 60,
    this.leadMinutes = 60,
    this.holdMinutes = 30,
    this.lateGraceMinutes = 15,
    this.minParty = 1,
    this.maxParty = 99,
    this.onlineTablePercent = 100,
    this.allowMultiTable = true,
    this.allowSeparateSeating = false,
  });

  /// Development fallback: the five Windows default tables with NO verified
  /// capacity, online off. Staff must verify seats before going online.
  static ReservationSettings unverifiedDefaults() => const ReservationSettings(
        version: 0,
        weekly: {},
        tables: [
          TableSpec(1),
          TableSpec(2),
          TableSpec(3),
          TableSpec(4),
          TableSpec(5),
        ],
      );

  TableSpec? table(int id) {
    for (final t in tables) {
      if (t.id == id) return t;
    }
    return null;
  }

  void validate() {
    bad() => throw const FormatException('Rezervasyon ayarları geçersiz.');
    if (slotStepMinutes < 5 || slotStepMinutes > 240) bad();
    if (durationMinutes < 15 || durationMinutes > 600) bad();
    if (bufferMinutes < 0 || bufferMinutes > 240) bad();
    if (horizonDays < 1 || horizonDays > 400) bad();
    if (leadMinutes < 0 || holdMinutes < 1 || lateGraceMinutes < 0) bad();
    if (minParty < 1 || maxParty < minParty || maxParty > 200) bad();
    if (onlineTablePercent < 0 || onlineTablePercent > 100) bad();
    final ids = <int>{};
    for (final t in tables) {
      if (!ids.add(t.id) || (t.seats != null && (t.seats! < 1 || t.seats! > 50))) {
        bad();
      }
    }
    final keys = <String>{};
    for (final c in combinations) {
      if (c.tables.length < 2 ||
          c.tables.toSet().length != c.tables.length ||
          !c.tables.every(ids.contains) ||
          c.seats < 1 ||
          !keys.add(c.key)) {
        bad();
      }
    }
    for (final entry in weekly.entries) {
      if (entry.key < 1 || entry.key > 7) bad();
      for (final w in entry.value) {
        if (w.firstStart < 0 || w.lastStart >= 1440 || w.lastStart < w.firstStart) {
          bad();
        }
      }
    }
  }

  Map<String, Object?> toJson() => {
        'version': version,
        'onlineEnabled': onlineEnabled,
        'utcOffsetMinutes': utcOffsetMinutes,
        'weekly': {
          for (final e in weekly.entries)
            '${e.key}': [for (final w in e.value) w.toJson()]
        },
        'specialDates': [for (final s in specialDates) s.toJson()],
        'slotStepMinutes': slotStepMinutes,
        'durationMinutes': durationMinutes,
        'bufferMinutes': bufferMinutes,
        'horizonDays': horizonDays,
        'leadMinutes': leadMinutes,
        'holdMinutes': holdMinutes,
        'lateGraceMinutes': lateGraceMinutes,
        'minParty': minParty,
        'maxParty': maxParty,
        'onlineTablePercent': onlineTablePercent,
        'allowMultiTable': allowMultiTable,
        'allowSeparateSeating': allowSeparateSeating,
        'tables': [for (final t in tables) t.toJson()],
        'combinations': [for (final c in combinations) c.toJson()],
      };

  static ReservationSettings fromJson(Map<String, Object?> j) {
    final s = ReservationSettings(
      version: j['version'] as int,
      onlineEnabled: j['onlineEnabled'] == true,
      utcOffsetMinutes: (j['utcOffsetMinutes'] as int?) ?? 180,
      weekly: {
        for (final e in ((j['weekly'] as Map?) ?? const {}).entries)
          int.parse(e.key as String): [
            for (final w in e.value as List)
              ServiceWindow.fromJson((w as Map).cast())
          ]
      },
      specialDates: [
        for (final s in (j['specialDates'] as List?) ?? const [])
          SpecialDate.fromJson((s as Map).cast())
      ],
      slotStepMinutes: j['slotStepMinutes'] as int,
      durationMinutes: j['durationMinutes'] as int,
      bufferMinutes: j['bufferMinutes'] as int,
      horizonDays: j['horizonDays'] as int,
      leadMinutes: j['leadMinutes'] as int,
      holdMinutes: j['holdMinutes'] as int,
      lateGraceMinutes: j['lateGraceMinutes'] as int,
      minParty: j['minParty'] as int,
      maxParty: j['maxParty'] as int,
      onlineTablePercent: j['onlineTablePercent'] as int,
      allowMultiTable: j['allowMultiTable'] != false,
      allowSeparateSeating: j['allowSeparateSeating'] == true,
      tables: [
        for (final t in j['tables'] as List) TableSpec.fromJson((t as Map).cast())
      ],
      combinations: [
        for (final c in (j['combinations'] as List?) ?? const [])
          TableCombination.fromJson((c as Map).cast())
      ],
    );
    s.validate();
    return s;
  }
}

// ---------------------------------------------------------------------------
// Time: local service clock <-> UTC instants
// ---------------------------------------------------------------------------

/// A requested start in local service time, e.g. `2027-03-01T19:30`.
class LocalSlot {
  final int year, month, day, minuteOfDay;
  const LocalSlot(this.year, this.month, this.day, this.minuteOfDay);

  static final _pattern = RegExp(r'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d)$');

  static LocalSlot parse(String text) {
    final m = _pattern.firstMatch(text);
    if (m == null) throw const ReservationException(ReservationErrorCode.closedSlot);
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    final h = int.parse(m[4]!), mi = int.parse(m[5]!);
    final check = DateTime.utc(y, mo, d);
    if (check.year != y || check.month != mo || check.day != d || h > 23 || mi > 59) {
      throw const ReservationException(ReservationErrorCode.closedSlot);
    }
    return LocalSlot(y, mo, d, h * 60 + mi);
  }

  String get date =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  int get isoWeekday => DateTime.utc(year, month, day).weekday;
  @override
  String toString() =>
      '${date}T${(minuteOfDay ~/ 60).toString().padLeft(2, '0')}:${(minuteOfDay % 60).toString().padLeft(2, '0')}';

  DateTime toUtc(int offsetMinutes) => DateTime.utc(year, month, day)
      .add(Duration(minutes: minuteOfDay - offsetMinutes));

  static LocalSlot fromUtc(DateTime utc, int offsetMinutes) {
    final local = utc.toUtc().add(Duration(minutes: offsetMinutes));
    return LocalSlot(local.year, local.month, local.day, local.hour * 60 + local.minute);
  }

  @override
  bool operator ==(Object other) => other is LocalSlot && other.toString() == toString();
  @override
  int get hashCode => toString().hashCode;
}

/// End-exclusive interval [start, end) in UTC.
class Interval {
  final DateTime start, end;
  Interval(this.start, this.end) {
    if (!end.isAfter(start)) throw ArgumentError('empty interval');
  }

  /// End-exclusive overlap, widened by [buffer] on both sides: a booking
  /// ending 19:00 and one starting 19:00 do not overlap unless a buffer is set.
  bool overlaps(Interval other, {Duration buffer = Duration.zero}) =>
      start.isBefore(other.end.add(buffer)) && other.start.isBefore(end.add(buffer));
}

// ---------------------------------------------------------------------------
// Occupancy inputs
// ---------------------------------------------------------------------------

enum AllocationState { hold, confirmed, released }

/// One table claimed by one reservation for one interval.
class TableAllocation {
  final String reservationId;
  final int table;
  final Interval interval;
  final AllocationState state;
  final DateTime? holdExpires;
  final bool online;
  const TableAllocation({
    required this.reservationId,
    required this.table,
    required this.interval,
    required this.state,
    this.holdExpires,
    this.online = false,
  });

  /// A hold counts until it expires; a released allocation never counts.
  bool activeAt(DateTime now) => switch (state) {
        AllocationState.confirmed => true,
        AllocationState.hold => holdExpires != null && holdExpires!.isAfter(now),
        AllocationState.released => false,
      };
}

/// Staff block: one table (or every table when [table] is null), or the online
/// channel only ([onlineOnly]). Blocks never cancel existing bookings.
class TableBlock {
  final int? table;
  final Interval interval;
  final bool onlineOnly;
  final String reason;
  const TableBlock(this.interval, {this.table, this.onlineOnly = false, this.reason = ''});
}

/// Public, identity-free state of one table for one slot (spec §3.3).
enum PublicTableState { available, held, reserved, blocked, unavailable }

const publicTableStateText = <PublicTableState, String>{
  PublicTableState.available: 'Müsait',
  PublicTableState.held: 'Onay Bekliyor',
  PublicTableState.reserved: 'Rezerve',
  PublicTableState.blocked: 'Bloke',
  PublicTableState.unavailable: 'Uygun Değil',
};

/// `unassigned`: staff booked the guest without choosing a table yet; the
/// table is picked when the guest arrives (owner 2026-12-18).
enum TableOptionKind { single, merged, separate, unassigned }

class TableOption {
  final List<int> tables;
  final int seats;
  final TableOptionKind kind;
  const TableOption(this.tables, this.seats, this.kind);
  int waste(int party) => seats - party;
  @override
  String toString() => '${tables.join('+')}($seats,${kind.name})';
}

enum BookingChannel { online, staff }

/// Everything the authority needs to decide one allocation.
class AllocationRequest {
  final LocalSlot slot;
  final int party;
  final List<int> tables;
  final BookingChannel channel;

  /// Customer accepted separate (non-merged) seating for a multi-table group.
  final bool acceptsSeparateSeating;

  /// When editing an existing reservation, its own allocations are ignored.
  final String? excludeReservation;
  final int? settingsVersion;
  const AllocationRequest({
    required this.slot,
    required this.party,
    required this.tables,
    this.channel = BookingChannel.online,
    this.acceptsSeparateSeating = false,
    this.excludeReservation,
    this.settingsVersion,
  });
}

/// Largest group staff may book (phone / WhatsApp / walk-in).
const staffMaxParty = 200;

class AllocationDecision {
  final Interval interval;
  final TableOption option;
  const AllocationDecision(this.interval, this.option);
}

// ---------------------------------------------------------------------------
// Availability engine
// ---------------------------------------------------------------------------

class AvailabilityEngine {
  final ReservationSettings settings;
  final List<TableAllocation> allocations;
  final List<TableBlock> blocks;
  final DateTime now;
  AvailabilityEngine(this.settings,
      {required this.allocations, this.blocks = const [], required DateTime now})
      : now = now.toUtc();

  Duration get _buffer => Duration(minutes: settings.bufferMinutes);

  List<ServiceWindow> windowsFor(String date) {
    for (final s in settings.specialDates) {
      if (s.date == date) return s.closed ? const [] : (s.windows ?? const []);
    }
    final weekday = DateTime.parse(date).weekday;
    return settings.weekly[weekday] ?? const [];
  }

  /// Bookable local starts for [date], ignoring occupancy and lead time.
  List<LocalSlot> slotsFor(String date) {
    final d = DateTime.parse(date);
    final out = <LocalSlot>[];
    for (final w in windowsFor(date)) {
      for (var m = w.firstStart; m <= w.lastStart; m += settings.slotStepMinutes) {
        out.add(LocalSlot(d.year, d.month, d.day, m));
      }
    }
    out.sort((a, b) => a.minuteOfDay.compareTo(b.minuteOfDay));
    return out;
  }

  /// Validates time rules and returns the UTC service interval.
  /// Online requests must hit a configured slot. Staff (phone / in person)
  /// may book any 5-minute start, also outside the online windows, because
  /// they agree the time with the guest; conflicts are still enforced.
  Interval intervalFor(LocalSlot slot, {BookingChannel channel = BookingChannel.online}) {
    final allowed = channel == BookingChannel.staff
        ? slot.minuteOfDay % 5 == 0
        : slotsFor(slot.date).contains(slot);
    if (!allowed) {
      throw const ReservationException(ReservationErrorCode.closedSlot);
    }
    final start = slot.toUtc(settings.utcOffsetMinutes);
    final lead = channel == BookingChannel.online ? settings.leadMinutes : 0;
    if (!start.isAfter(now.add(Duration(minutes: lead)))) {
      throw const ReservationException(ReservationErrorCode.tooSoon);
    }
    if (start.isAfter(now.add(Duration(days: settings.horizonDays)))) {
      throw const ReservationException(ReservationErrorCode.outsideHorizon);
    }
    return Interval(start, start.add(Duration(minutes: settings.durationMinutes)));
  }

  Iterable<TableAllocation> _active(Interval interval, String? exclude) => allocations.where(
      (a) =>
          a.reservationId != exclude &&
          a.activeAt(now) &&
          a.interval.overlaps(interval, buffer: _buffer));

  bool _blocked(int table, Interval interval, BookingChannel channel) => blocks.any((b) =>
      (b.table == null || b.table == table) &&
      (!b.onlineOnly || channel == BookingChannel.online) &&
      b.interval.overlaps(interval));

  /// Online: verified seats and online-visible. Staff: any known table; an
  /// unverified seat count is then simply not checked (staff see the room).
  bool _offerable(int table, BookingChannel channel) {
    final spec = settings.table(table);
    if (spec == null) return false;
    if (channel == BookingChannel.staff) return true;
    return spec.seats != null && spec.onlineVisible;
  }

  bool _seatsKnown(List<int> tables) => tables.every((t) => settings.table(t)?.seats != null);

  /// Per-table state for one interval. Never contains who booked a table.
  Map<int, PublicTableState> tableStates(Interval interval,
      {BookingChannel channel = BookingChannel.online, String? excludeReservation}) {
    final active = _active(interval, excludeReservation).toList();
    return {
      for (final t in settings.tables)
        t.id: !_offerable(t.id, channel)
            ? PublicTableState.unavailable
            : _blocked(t.id, interval, channel)
                ? PublicTableState.blocked
                : active.any((a) => a.table == t.id && a.state == AllocationState.confirmed)
                    ? PublicTableState.reserved
                    : active.any((a) => a.table == t.id)
                        ? PublicTableState.held
                        : PublicTableState.available,
    };
  }

  int _onlineLimit() {
    final visible = settings.tables.where((t) => t.seats != null && t.onlineVisible).length;
    return (visible * settings.onlineTablePercent) ~/ 100;
  }

  int _onlineUsed(Interval interval, String? exclude) =>
      _active(interval, exclude).where((a) => a.online).map((a) => a.table).toSet().length;

  /// Classifies an exact table set, or null when it is not an allowed option.
  TableOption? optionFor(List<int> rawTables, BookingChannel channel,
      {bool acceptsSeparate = false}) {
    final tables = [...rawTables]..sort();
    if (tables.isEmpty || tables.toSet().length != tables.length) return null;
    if (!tables.every((t) => _offerable(t, channel))) return null;
    if (tables.length == 1) {
      return TableOption(tables, settings.table(tables.single)!.seats ?? 0, TableOptionKind.single);
    }
    if (!settings.allowMultiTable && channel == BookingChannel.online) return null;
    for (final c in settings.combinations) {
      if (c.key == tables.join('+') &&
          (channel == BookingChannel.staff || c.onlineVisible) &&
          (c.physicalMerge || acceptsSeparate)) {
        return TableOption(tables, c.seats,
            c.physicalMerge ? TableOptionKind.merged : TableOptionKind.separate);
      }
    }
    if (settings.allowSeparateSeating && acceptsSeparate) {
      final seats = tables.fold<int>(0, (s, t) => s + (settings.table(t)!.seats ?? 0));
      return TableOption(tables, seats, TableOptionKind.separate);
    }
    // Staff may seat one group at several tables they choose themselves.
    if (channel == BookingChannel.staff) {
      final seats = tables.fold<int>(0, (s, t) => s + (settings.table(t)!.seats ?? 0));
      return TableOption(tables, seats, TableOptionKind.separate);
    }
    return null;
  }

  /// `Akıllı Masa Önerisi`: free options that seat [party], least wasted seats
  /// first, then fewer tables, single before merged before separate.
  List<TableOption> suggestions(LocalSlot slot, int party,
      {BookingChannel channel = BookingChannel.online, String? excludeReservation}) {
    final interval = intervalFor(slot, channel: channel);
    final states = tableStates(interval, channel: channel, excludeReservation: excludeReservation);
    bool free(List<int> ts) => ts.every((t) => states[t] == PublicTableState.available);
    final options = <TableOption>[];
    for (final t in settings.tables) {
      final o = optionFor([t.id], channel);
      if (o != null && o.seats >= party && free(o.tables)) options.add(o);
    }
    if (settings.allowMultiTable) {
      for (final c in settings.combinations) {
        final o = optionFor(c.tables, channel, acceptsSeparate: !c.physicalMerge);
        if (o != null && o.seats >= party && free(o.tables)) options.add(o);
      }
    }
    options.sort((a, b) {
      final w = a.waste(party).compareTo(b.waste(party));
      if (w != 0) return w;
      final n = a.tables.length.compareTo(b.tables.length);
      if (n != 0) return n;
      return a.kind.index.compareTo(b.kind.index);
    });
    return options;
  }

  /// The authoritative decision. Call inside the same write transaction that
  /// stores the allocation so the check and the claim are atomic.
  AllocationDecision decide(AllocationRequest r) {
    if (r.settingsVersion != null && r.settingsVersion != settings.version) {
      throw const ReservationException(ReservationErrorCode.stale);
    }
    if (r.channel == BookingChannel.online && !settings.onlineEnabled) {
      throw const ReservationException(ReservationErrorCode.onlineDisabled);
    }
    // Staff take big groups by phone too (owner 2026-12-18: 16 was refused);
    // the online limit only applies to the website.
    final staff = r.channel == BookingChannel.staff;
    if (staff ? r.party < 1 || r.party > staffMaxParty : r.party < settings.minParty || r.party > settings.maxParty) {
      throw const ReservationException(ReservationErrorCode.partySize);
    }
    final interval = intervalFor(r.slot, channel: r.channel);
    if (staff && r.tables.isEmpty) {
      return AllocationDecision(interval, const TableOption([], 0, TableOptionKind.unassigned));
    }
    if (r.channel == BookingChannel.online) {
      for (final t in r.tables) {
        final spec = settings.table(t);
        if (spec != null && spec.seats == null) {
          throw ReservationException(ReservationErrorCode.unverifiedCapacity, tables: [t]);
        }
      }
    }
    final option = optionFor(r.tables, r.channel, acceptsSeparate: r.acceptsSeparateSeating);
    if (option == null) {
      throw const ReservationException(ReservationErrorCode.invalidArrangement);
    }
    // Staff may squeeze a group in (extra chairs); the website may not.
    if (!staff && _seatsKnown(option.tables) && option.seats < r.party) {
      throw const ReservationException(ReservationErrorCode.invalidCapacity);
    }
    final states =
        tableStates(interval, channel: r.channel, excludeReservation: r.excludeReservation);
    final taken = [for (final t in option.tables) if (states[t] != PublicTableState.available) t];
    if (taken.isNotEmpty) {
      throw ReservationException(ReservationErrorCode.conflict, tables: taken);
    }
    if (r.channel == BookingChannel.online &&
        _onlineUsed(interval, r.excludeReservation) + option.tables.length > _onlineLimit()) {
      throw const ReservationException(ReservationErrorCode.onlineQuota);
    }
    return AllocationDecision(interval, option);
  }
}

// ---------------------------------------------------------------------------
// State model (spec §6.3) — separate dimensions
// ---------------------------------------------------------------------------

enum ReservationStatus {
  requested,
  pendingAuthority,
  awaitingConfirmation,
  confirmed,
  checkedIn,
  completed,
  cancelled,
  expired,
  noShow,
  rejected,
}

const reservationStatusText = <ReservationStatus, String>{
  ReservationStatus.requested: 'Talep Alındı',
  ReservationStatus.pendingAuthority: 'İşlem Bekliyor',
  ReservationStatus.awaitingConfirmation: 'Onay Bekliyor',
  ReservationStatus.confirmed: 'Onaylandı',
  ReservationStatus.checkedIn: 'Misafir Geldi',
  ReservationStatus.completed: 'Tamamlandı',
  ReservationStatus.cancelled: 'İptal Edildi',
  ReservationStatus.expired: 'Onay Süresi Doldu',
  ReservationStatus.noShow: 'Gelmedi',
  ReservationStatus.rejected: 'Reddedildi',
};

enum ContactState {
  notContacted,
  queued,
  requested,
  unreachable,
  retryScheduled,
  customerReplied,
  verballyConfirmed,
}

const contactStateText = <ContactState, String>{
  ContactState.notContacted: 'İletişim kurulmadı',
  ContactState.queued: 'Sırada',
  ContactState.requested: 'Onay istendi',
  ContactState.unreachable: 'Ulaşılamadı',
  ContactState.retryScheduled: 'Tekrar Aranacak',
  ContactState.customerReplied: 'Müşteri yanıtladı',
  ContactState.verballyConfirmed: 'Telefonla onaylandı',
};

enum PreorderState { none, draft, submitted, accepted, preparing, ready, converted, cancelled }

/// How a confirmation was obtained. Delivery or a read receipt is never one.
enum ConfirmationMethod { secureLink, whatsappReply, phoneCall, inPerson }

enum ReservationAction {
  accept, // authority validated and holds tables
  defer, // authority unreachable / needs staff review
  confirm,
  reject,
  cancel,
  expire,
  checkIn,
  noShow,
  complete,
  recover, // audited staff correction back to awaitingConfirmation
}

/// Who/what performed an action. [staffId] is required for staff actions.
class Actor {
  final String kind; // 'customer' | 'staff' | 'system'
  final String? staffId;
  const Actor.customer() : kind = 'customer', staffId = null;
  const Actor.system() : kind = 'system', staffId = null;
  const Actor.staff(String id) : kind = 'staff', staffId = id;
  bool get isStaff => kind == 'staff' && (staffId?.isNotEmpty ?? false);
}

class TransitionContext {
  final Actor actor;
  final DateTime now;
  final DateTime serviceStart;
  final int lateGraceMinutes;
  final ConfirmationMethod? method;

  /// Staff explicitly ticked "Müşteriyle konuştum" — pressing call is not enough.
  final bool spokeToCustomer;
  final String reason;

  /// For [ReservationAction.confirm]/[recover]: a fresh authoritative
  /// allocation exists for this reservation.
  final bool allocationValid;
  final bool hasActiveOrder;
  const TransitionContext({
    required this.actor,
    required this.now,
    required this.serviceStart,
    this.lateGraceMinutes = 15,
    this.method,
    this.spokeToCustomer = false,
    this.reason = '',
    this.allocationValid = false,
    this.hasActiveOrder = false,
  });
}

class ReservationStateMachine {
  static const _graph = <ReservationStatus, Map<ReservationAction, ReservationStatus>>{
    ReservationStatus.requested: {
      ReservationAction.accept: ReservationStatus.awaitingConfirmation,
      ReservationAction.defer: ReservationStatus.pendingAuthority,
      ReservationAction.reject: ReservationStatus.rejected,
      ReservationAction.cancel: ReservationStatus.cancelled,
    },
    ReservationStatus.pendingAuthority: {
      ReservationAction.accept: ReservationStatus.awaitingConfirmation,
      ReservationAction.reject: ReservationStatus.rejected,
      ReservationAction.cancel: ReservationStatus.cancelled,
    },
    ReservationStatus.awaitingConfirmation: {
      ReservationAction.confirm: ReservationStatus.confirmed,
      ReservationAction.expire: ReservationStatus.expired,
      ReservationAction.cancel: ReservationStatus.cancelled,
      ReservationAction.reject: ReservationStatus.rejected,
    },
    ReservationStatus.confirmed: {
      ReservationAction.checkIn: ReservationStatus.checkedIn,
      ReservationAction.noShow: ReservationStatus.noShow,
      ReservationAction.cancel: ReservationStatus.cancelled,
    },
    ReservationStatus.checkedIn: {
      ReservationAction.complete: ReservationStatus.completed,
    },
    ReservationStatus.expired: {ReservationAction.recover: ReservationStatus.awaitingConfirmation},
    ReservationStatus.cancelled: {ReservationAction.recover: ReservationStatus.awaitingConfirmation},
    ReservationStatus.noShow: {ReservationAction.recover: ReservationStatus.confirmed},
  };

  static const _staffOnly = {
    ReservationAction.reject,
    ReservationAction.checkIn,
    ReservationAction.noShow,
    ReservationAction.complete,
    ReservationAction.recover,
  };

  /// Returns the next status or throws. Same-state repeats are idempotent and
  /// return the current status.
  static ReservationStatus next(
      ReservationStatus current, ReservationAction action, TransitionContext c) {
    final target = _graph[current]?[action];
    if (target == null) {
      if (_idempotent(current, action)) return current;
      throw const ReservationException(ReservationErrorCode.invalidTransition);
    }
    deny() => throw const ReservationException(ReservationErrorCode.unauthorized);
    if (_staffOnly.contains(action) && !c.actor.isStaff) deny();
    switch (action) {
      case ReservationAction.accept:
      case ReservationAction.defer:
      case ReservationAction.expire:
        if (c.actor.isStaff || c.actor.kind == 'system') break;
        deny();
      case ReservationAction.confirm:
        if (!c.allocationValid) {
          throw const ReservationException(ReservationErrorCode.expiredHold);
        }
        switch (c.method) {
          case ConfirmationMethod.phoneCall:
          case ConfirmationMethod.inPerson:
            if (!c.actor.isStaff || !c.spokeToCustomer) deny();
          case ConfirmationMethod.whatsappReply:
            // Manual WhatsApp (owner 2026-12-18): staff may record a reply
            // they read themselves, but only by explicitly ticking it.
            if (c.actor.isStaff && c.spokeToCustomer) break;
            if (c.actor.kind != 'customer' && c.actor.kind != 'system') deny();
          case ConfirmationMethod.secureLink:
            if (c.actor.kind != 'customer' && c.actor.kind != 'system') deny();
          case null:
            deny();
        }
      case ReservationAction.cancel:
        if (c.hasActiveOrder) {
          throw const ReservationException(ReservationErrorCode.invalidTransition);
        }
        if (c.actor.isStaff && c.reason.trim().isEmpty) {
          throw const ReservationException(ReservationErrorCode.invalidTransition);
        }
      case ReservationAction.noShow:
        final cutoff = c.serviceStart.add(Duration(minutes: c.lateGraceMinutes));
        if (c.now.isBefore(cutoff) || c.hasActiveOrder) {
          throw const ReservationException(ReservationErrorCode.invalidTransition);
        }
      case ReservationAction.recover:
        if (c.reason.trim().isEmpty || !c.allocationValid) {
          throw const ReservationException(ReservationErrorCode.invalidTransition);
        }
      case ReservationAction.reject:
      case ReservationAction.checkIn:
      case ReservationAction.complete:
        break;
    }
    return target;
  }

  static bool _idempotent(ReservationStatus s, ReservationAction a) =>
      (s == ReservationStatus.confirmed && a == ReservationAction.confirm) ||
      (s == ReservationStatus.cancelled && a == ReservationAction.cancel) ||
      (s == ReservationStatus.expired && a == ReservationAction.expire) ||
      (s == ReservationStatus.checkedIn && a == ReservationAction.checkIn);

  /// Statuses whose table allocations still count as occupying tables.
  static bool holdsTables(ReservationStatus s) => const {
        ReservationStatus.awaitingConfirmation,
        ReservationStatus.confirmed,
        ReservationStatus.checkedIn,
      }.contains(s);
}

// ---------------------------------------------------------------------------
// Contact validation (spec §3.4)
// ---------------------------------------------------------------------------

/// Normalizes to E.164. Türkiye-friendly: `0532…`, `532…` and `90532…` become
/// `+90532…`; other countries must be written with `+` or `00`.
String normalizePhone(String raw) {
  var s = raw.trim().replaceAll(RegExp(r'[\s().-]'), '');
  if (s.startsWith('00')) s = '+${s.substring(2)}';
  if (!s.startsWith('+')) {
    if (RegExp(r'^0[2-9]\d{9}$').hasMatch(s)) {
      s = '+9$s';
    } else if (RegExp(r'^[2-9]\d{9}$').hasMatch(s)) {
      s = '+90$s';
    } else if (RegExp(r'^90[2-9]\d{9}$').hasMatch(s)) {
      s = '+$s';
    } else {
      throw const ReservationException(ReservationErrorCode.invalidContact);
    }
  }
  if (!RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(s)) {
    throw const ReservationException(ReservationErrorCode.invalidContact);
  }
  if (s.startsWith('+90') && !RegExp(r'^\+90[2-9]\d{9}$').hasMatch(s)) {
    throw const ReservationException(ReservationErrorCode.invalidContact);
  }
  return s;
}

/// `Ad Soyad`: at least two words, letters only, 3–90 characters.
String normalizeFullName(String raw) {
  final s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (s.length < 3 ||
      s.length > 90 ||
      !RegExp(r"^\p{L}[\p{L}.'’-]*( \p{L}[\p{L}.'’-]*)+$", unicode: true).hasMatch(s)) {
    throw const ReservationException(ReservationErrorCode.invalidContact);
  }
  return s;
}

/// Masked phone for staff lists without the right to see full contacts.
String maskPhone(String e164) =>
    e164.length < 7 ? '•••' : '${e164.substring(0, 3)} ••• ••• ${e164.substring(e164.length - 2)}';

// ---------------------------------------------------------------------------
// Pre-order price snapshot (spec §3.5) — integer kuruş, never revenue
// ---------------------------------------------------------------------------

class CatalogItem {
  final String id;
  final String name;
  final int cents;
  final bool available;
  const CatalogItem(this.id, this.name, this.cents, {this.available = true});
}

class PreorderLine {
  final String productId;
  final int quantity;

  /// Price the customer saw; must equal the current catalog price.
  final int seenCents;
  const PreorderLine(this.productId, this.quantity, this.seenCents);
}

class PricedPreorder {
  final List<({String id, String name, int cents, int quantity})> lines;
  final int estimatedTotalCents;
  final int catalogVersion;
  const PricedPreorder(this.lines, this.estimatedTotalCents, this.catalogVersion);
}

/// Freezes a price snapshot. Any unknown, unavailable or re-priced product
/// fails with [ReservationErrorCode.productChanged] listing nothing personal.
PricedPreorder pricePreorder(
    List<PreorderLine> lines, Map<String, CatalogItem> catalog, int catalogVersion,
    {int maxLines = 60, int maxQuantity = 30}) {
  if (lines.length > maxLines) {
    throw const ReservationException(ReservationErrorCode.productChanged);
  }
  final seen = <String>{};
  final out = <({String id, String name, int cents, int quantity})>[];
  var total = 0;
  for (final l in lines) {
    final item = catalog[l.productId];
    if (item == null ||
        !item.available ||
        item.cents != l.seenCents ||
        l.quantity < 1 ||
        l.quantity > maxQuantity ||
        !seen.add(l.productId)) {
      throw const ReservationException(ReservationErrorCode.productChanged);
    }
    out.add((id: item.id, name: item.name, cents: item.cents, quantity: l.quantity));
    total += item.cents * l.quantity;
  }
  return PricedPreorder(List.unmodifiable(out), total, catalogVersion);
}
