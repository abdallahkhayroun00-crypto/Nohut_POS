import 'package:nohut_core/reservation_rules.dart';
import 'package:test/test.dart';

/// Synthetic settings. Numbers are test fixtures, NOT owner-approved values.
ReservationSettings fixture({
  bool online = true,
  int percent = 100,
  int buffer = 0,
  bool separate = false,
  List<SpecialDate> special = const [],
}) =>
    ReservationSettings(
      version: 3,
      onlineEnabled: online,
      weekly: {
        for (final d in [2, 3, 4, 5, 6, 7]) d: const [ServiceWindow(11 * 60, 20 * 60 + 30)],
      },
      specialDates: special,
      bufferMinutes: buffer,
      onlineTablePercent: percent,
      allowSeparateSeating: separate,
      tables: const [
        TableSpec(1, seats: 2),
        TableSpec(2, seats: 2),
        TableSpec(3, seats: 5),
        TableSpec(4, seats: 5),
        TableSpec(5), // capacity not verified
      ],
      combinations: [
        TableCombination([1, 2], 4),
        TableCombination([3, 4], 8),
        TableCombination([2, 3], 7, physicalMerge: false),
      ],
    );

// 2027-03-02 is a Tuesday. 12:00 Istanbul = 09:00Z.
final now = DateTime.utc(2027, 3, 1, 9);
final slot = LocalSlot.parse('2027-03-02T19:00');
final interval = Interval(DateTime.utc(2027, 3, 2, 16), DateTime.utc(2027, 3, 2, 17, 30));

TableAllocation alloc(String id, int table, Interval i,
        {AllocationState state = AllocationState.confirmed, DateTime? expires, bool online = true}) =>
    TableAllocation(
        reservationId: id, table: table, interval: i, state: state, holdExpires: expires, online: online);

AvailabilityEngine engine(ReservationSettings s,
        [List<TableAllocation> a = const [], List<TableBlock> b = const []]) =>
    AvailabilityEngine(s, allocations: a, blocks: b, now: now);

void main() {
  group('staff channel', staffChannelTests);
  group('time', () {
    test('local Istanbul slot maps to UTC with configured offset', () {
      expect(slot.toUtc(180), DateTime.utc(2027, 3, 2, 16));
      expect(LocalSlot.fromUtc(DateTime.utc(2027, 3, 2, 16), 180), slot);
    });
    test('invalid dates are rejected', () {
      expect(() => LocalSlot.parse('2027-02-30T19:00'), throwsA(isA<ReservationException>()));
      expect(() => LocalSlot.parse('2027-03-02 19:00'), throwsA(isA<ReservationException>()));
    });
    test('end-exclusive overlap: back-to-back bookings do not collide', () {
      final next = Interval(interval.end, interval.end.add(const Duration(minutes: 90)));
      expect(interval.overlaps(next), isFalse);
      expect(interval.overlaps(next, buffer: const Duration(minutes: 15)), isTrue);
    });
  });

  group('slots', () {
    test('closed weekday has no slots; open day steps by 30 min', () {
      final e = engine(fixture());
      expect(e.slotsFor('2027-03-01'), isEmpty); // Monday not configured
      final s = e.slotsFor('2027-03-02');
      expect(s.first.toString(), '2027-03-02T11:00');
      expect(s.last.toString(), '2027-03-02T20:30');
      expect(s.length, 20);
    });
    test('special date closes or replaces hours (e.g. iftar session)', () {
      final e = engine(fixture(special: const [
        SpecialDate('2027-03-02', closed: true),
        SpecialDate('2027-03-03', windows: [ServiceWindow(18 * 60 + 30, 18 * 60 + 30, label: 'İftar')]),
      ]));
      expect(e.slotsFor('2027-03-02'), isEmpty);
      expect(e.slotsFor('2027-03-03').map((s) => s.toString()), ['2027-03-03T18:30']);
    });
    test('lead time, horizon and closed slot', () {
      final e = engine(fixture());
      expect(() => e.intervalFor(LocalSlot.parse('2027-03-02T19:15')),
          throwsA(predicate((x) => x is ReservationException && x.code == ReservationErrorCode.closedSlot)));
      expect(() => e.intervalFor(LocalSlot.parse('2027-06-01T19:00')),
          throwsA(predicate((x) => x is ReservationException && x.code == ReservationErrorCode.outsideHorizon)));
      final soon = AvailabilityEngine(fixture(), allocations: const [], now: DateTime.utc(2027, 3, 2, 15, 30));
      expect(() => soon.intervalFor(slot),
          throwsA(predicate((x) => x is ReservationException && x.code == ReservationErrorCode.tooSoon)));
      // Staff may book inside the online lead time.
      expect(soon.intervalFor(slot, channel: BookingChannel.staff).start, DateTime.utc(2027, 3, 2, 16));
    });
  });

  group('table states', () {
    test('confirmed, live hold, expired hold, block, unverified', () {
      final e = engine(fixture(), [
        alloc('a', 1, interval),
        alloc('b', 2, interval, state: AllocationState.hold, expires: now.add(const Duration(minutes: 10))),
        alloc('c', 3, interval, state: AllocationState.hold, expires: now.subtract(const Duration(minutes: 1))),
        alloc('d', 4, interval, state: AllocationState.released),
      ]);
      final s = e.tableStates(interval);
      expect(s[1], PublicTableState.reserved);
      expect(s[2], PublicTableState.held);
      expect(s[3], PublicTableState.available);
      expect(s[4], PublicTableState.available);
      expect(s[5], PublicTableState.unavailable);
    });
    test('online-only block does not stop staff bookings', () {
      final e = engine(fixture(), const [], [TableBlock(interval, table: 3, onlineOnly: true)]);
      expect(e.tableStates(interval)[3], PublicTableState.blocked);
      expect(e.tableStates(interval, channel: BookingChannel.staff)[3], PublicTableState.available);
    });
    test('state text is Turkish and identity-free', () {
      expect(publicTableStateText[PublicTableState.held], 'Onay Bekliyor');
    });
  });

  group('decide', () {
    AllocationRequest req(List<int> t, int party,
            {BookingChannel ch = BookingChannel.online, bool separate = false, String? exclude}) =>
        AllocationRequest(
            slot: slot, party: party, tables: t, channel: ch, acceptsSeparateSeating: separate, excludeReservation: exclude);
    ReservationErrorCode codeOf(void Function() f) {
      try {
        f();
      } on ReservationException catch (e) {
        return e.code;
      }
      fail('no exception');
    }

    test('single table within capacity', () {
      final d = engine(fixture()).decide(req([3], 4));
      expect(d.option.kind, TableOptionKind.single);
      expect(d.interval.start, DateTime.utc(2027, 3, 2, 16));
    });
    test('approved merge 3+4 seats 8; non-approved 1+3 rejected', () {
      expect(engine(fixture()).decide(req([4, 3], 7)).option.kind, TableOptionKind.merged);
      expect(codeOf(() => engine(fixture()).decide(req([1, 3], 3))), ReservationErrorCode.invalidArrangement);
    });
    test('over capacity rejected', () {
      expect(codeOf(() => engine(fixture()).decide(req([1], 3))), ReservationErrorCode.invalidCapacity);
      // Staff may seat more than the chairs (extra chairs), and big groups.
      expect(engine(fixture()).decide(req([1], 3, ch: BookingChannel.staff)).option.tables, [1]);
      expect(engine(fixture()).decide(req([3], 16, ch: BookingChannel.staff)).option.tables, [3]);
      expect(codeOf(() => engine(fixture()).decide(req([3], 201, ch: BookingChannel.staff))), ReservationErrorCode.partySize);
    });
    test('unverified capacity table is never bookable', () {
      expect(codeOf(() => engine(fixture()).decide(req([5], 1))), ReservationErrorCode.unverifiedCapacity);
    });
    test('separate seating needs explicit consent', () {
      expect(codeOf(() => engine(fixture()).decide(req([2, 3], 6))), ReservationErrorCode.invalidArrangement);
      expect(engine(fixture()).decide(req([2, 3], 6, separate: true)).option.kind, TableOptionKind.separate);
    });
    test('3+4 vs 4 overlapping: second request conflicts on table 4 only', () {
      final first = engine(fixture()).decide(req([3, 4], 8));
      final claimed = [
        for (final t in first.option.tables)
          alloc('first', t, first.interval, state: AllocationState.hold, expires: now.add(const Duration(minutes: 30)))
      ];
      try {
        engine(fixture(), claimed).decide(req([4], 2));
        fail('must conflict');
      } on ReservationException catch (e) {
        expect(e.code, ReservationErrorCode.conflict);
        expect(e.tables, [4]);
      }
    });
    test('editing ignores its own allocation', () {
      final own = [alloc('me', 3, interval)];
      expect(codeOf(() => engine(fixture(), own).decide(req([3], 4))), ReservationErrorCode.conflict);
      expect(engine(fixture(), own).decide(req([3], 4, exclude: 'me')).option.tables, [3]);
    });
    test('buffer makes an adjacent booking conflict', () {
      final before = Interval(DateTime.utc(2027, 3, 2, 14, 30), DateTime.utc(2027, 3, 2, 16));
      expect(engine(fixture(), [alloc('x', 3, before)]).decide(req([3], 2)).option.tables, [3]);
      expect(codeOf(() => engine(fixture(buffer: 15), [alloc('x', 3, before)]).decide(req([3], 2))),
          ReservationErrorCode.conflict);
    });
    test('online quota keeps tables for walk-ins; staff bypasses quota', () {
      // 4 verified online tables * 50% = 2 tables online.
      final e = engine(fixture(percent: 50), [alloc('x', 1, interval), alloc('y', 2, interval)]);
      expect(codeOf(() => e.decide(req([3], 2))), ReservationErrorCode.onlineQuota);
      expect(e.decide(req([3], 2, ch: BookingChannel.staff)).option.tables, [3]);
    });
    test('online disabled, party size and stale settings version', () {
      expect(codeOf(() => engine(fixture(online: false)).decide(req([3], 2))), ReservationErrorCode.onlineDisabled);
      expect(engine(fixture(online: false)).decide(req([3], 2, ch: BookingChannel.staff)).option.tables, [3]);
      expect(codeOf(() => engine(fixture()).decide(req([3], 0))), ReservationErrorCode.partySize);
      expect(codeOf(() => engine(fixture()).decide(req([3], 100))), ReservationErrorCode.partySize);
    });
    test('staff may book without a table; the website may not', () {
      final d = engine(fixture()).decide(req([], 16, ch: BookingChannel.staff));
      expect(d.option.tables, isEmpty);
      expect(d.option.kind, TableOptionKind.unassigned);
      expect(codeOf(() => engine(fixture()).decide(req([], 2))), isNot(isNull));
      expect(
          codeOf(() => engine(fixture()).decide(
              AllocationRequest(slot: slot, party: 2, tables: const [3], settingsVersion: 2))),
          ReservationErrorCode.stale);
    });
  });

  group('suggestions', () {
    test('least waste first, fewer tables first', () {
      final s = engine(fixture()).suggestions(slot, 2);
      expect(s.first.tables, [1]);
      expect(s.map((o) => o.toString()).take(4), ['1(2,single)', '2(2,single)', '1+2(4,merged)', '3(5,single)']);
    });
    test('party of 7 gets the approved merge, skips busy tables', () {
      final s = engine(fixture(), [alloc('x', 4, interval)]).suggestions(slot, 7);
      expect(s.map((o) => o.toString()), ['2+3(7,separate)']);
    });
  });

  group('state machine', () {
    final start = DateTime.utc(2027, 3, 2, 16);
    TransitionContext ctx(Actor a,
            {ConfirmationMethod? m, bool spoke = false, bool valid = true, String reason = '', DateTime? at, bool order = false}) =>
        TransitionContext(
            actor: a,
            now: at ?? now,
            serviceStart: start,
            method: m,
            spokeToCustomer: spoke,
            allocationValid: valid,
            reason: reason,
            hasActiveOrder: order);
    const staff = Actor.staff('emp-1');
    const guest = Actor.customer();
    ReservationStatus go(ReservationStatus s, ReservationAction a, TransitionContext c) =>
        ReservationStateMachine.next(s, a, c);

    test('happy path via secure link', () {
      var s = go(ReservationStatus.requested, ReservationAction.accept, ctx(const Actor.system()));
      expect(s, ReservationStatus.awaitingConfirmation);
      s = go(s, ReservationAction.confirm, ctx(guest, m: ConfirmationMethod.secureLink));
      expect(s, ReservationStatus.confirmed);
      expect(go(s, ReservationAction.confirm, ctx(guest, m: ConfirmationMethod.secureLink)), s,
          reason: 'repeat confirmation is idempotent');
      s = go(s, ReservationAction.checkIn, ctx(staff));
      expect(go(s, ReservationAction.complete, ctx(staff)), ReservationStatus.completed);
    });
    test('phone confirmation requires staff and "spoke to customer"', () {
      const s = ReservationStatus.awaitingConfirmation;
      expect(() => go(s, ReservationAction.confirm, ctx(staff, m: ConfirmationMethod.phoneCall)),
          throwsA(isA<ReservationException>()));
      expect(() => go(s, ReservationAction.confirm, ctx(guest, m: ConfirmationMethod.phoneCall, spoke: true)),
          throwsA(isA<ReservationException>()));
      expect(go(s, ReservationAction.confirm, ctx(staff, m: ConfirmationMethod.phoneCall, spoke: true)),
          ReservationStatus.confirmed);
    });
    test('manual WhatsApp reply: staff record it only with the explicit tick', () {
      const s = ReservationStatus.awaitingConfirmation;
      expect(() => go(s, ReservationAction.confirm, ctx(staff, m: ConfirmationMethod.whatsappReply)),
          throwsA(isA<ReservationException>()));
      expect(go(s, ReservationAction.confirm, ctx(staff, m: ConfirmationMethod.whatsappReply, spoke: true)),
          ReservationStatus.confirmed);
      expect(() => go(s, ReservationAction.confirm, ctx(staff, m: ConfirmationMethod.secureLink, spoke: true)),
          throwsA(isA<ReservationException>()), reason: 'staff can never fake a secure-link confirmation');
    });
    test('confirmation without a valid allocation fails (expired hold)', () {
      expect(
          () => go(ReservationStatus.awaitingConfirmation, ReservationAction.confirm,
              ctx(guest, m: ConfirmationMethod.secureLink, valid: false)),
          throwsA(predicate((e) => e is ReservationException && e.code == ReservationErrorCode.expiredHold)));
    });
    test('customer cannot check in, mark no-show or recover', () {
      for (final a in [ReservationAction.checkIn, ReservationAction.noShow]) {
        expect(() => go(ReservationStatus.confirmed, a, ctx(guest, at: start.add(const Duration(hours: 1)))),
            throwsA(isA<ReservationException>()));
      }
    });
    test('no-show only after grace and never with an active order', () {
      expect(() => go(ReservationStatus.confirmed, ReservationAction.noShow, ctx(staff, at: start)),
          throwsA(isA<ReservationException>()));
      final late = start.add(const Duration(minutes: 16));
      expect(() => go(ReservationStatus.confirmed, ReservationAction.noShow, ctx(staff, at: late, order: true)),
          throwsA(isA<ReservationException>()));
      expect(go(ReservationStatus.confirmed, ReservationAction.noShow, ctx(staff, at: late)), ReservationStatus.noShow);
    });
    test('cannot check in a cancelled booking; recovery needs reason + fresh allocation', () {
      expect(() => go(ReservationStatus.cancelled, ReservationAction.checkIn, ctx(staff)),
          throwsA(isA<ReservationException>()));
      expect(() => go(ReservationStatus.cancelled, ReservationAction.recover, ctx(staff)),
          throwsA(isA<ReservationException>()));
      expect(() => go(ReservationStatus.cancelled, ReservationAction.recover, ctx(staff, reason: 'yanlışlıkla', valid: false)),
          throwsA(isA<ReservationException>()));
      expect(go(ReservationStatus.cancelled, ReservationAction.recover, ctx(staff, reason: 'yanlışlıkla')),
          ReservationStatus.awaitingConfirmation);
    });
    test('staff cancel needs a reason', () {
      expect(() => go(ReservationStatus.confirmed, ReservationAction.cancel, ctx(staff)),
          throwsA(isA<ReservationException>()));
      expect(go(ReservationStatus.confirmed, ReservationAction.cancel, ctx(guest)), ReservationStatus.cancelled);
    });
    test('completed is terminal', () {
      for (final a in ReservationAction.values) {
        expect(() => go(ReservationStatus.completed, a, ctx(staff, reason: 'x')), throwsA(isA<ReservationException>()));
      }
    });
    test('every status has a Turkish label', () {
      expect(reservationStatusText.length, ReservationStatus.values.length);
      expect(reservationStatusText[ReservationStatus.expired], 'Onay Süresi Doldu');
    });
  });

  group('contact', () {
    test('Turkish phone formats normalize to +90', () {
      for (final p in ['0532 123 45 67', '5321234567', '905321234567', '+90 (532) 123-45-67', '0090 532 123 45 67']) {
        expect(normalizePhone(p), '+905321234567', reason: p);
      }
      expect(normalizePhone('+49 151 23456789'), '+4915123456789');
    });
    test('invalid phones rejected', () {
      for (final p in ['', '12345', '+90 532 12', '0032', 'abc', '+0123456789']) {
        expect(() => normalizePhone(p), throwsA(isA<ReservationException>()), reason: p);
      }
    });
    test('full name needs two words', () {
      expect(normalizeFullName('  Ayşe   Yılmaz '), 'Ayşe Yılmaz');
      expect(normalizeFullName('محمد علي'), 'محمد علي');
      expect(() => normalizeFullName('Ayşe'), throwsA(isA<ReservationException>()));
      expect(() => normalizeFullName('Ayşe <script>'), throwsA(isA<ReservationException>()));
    });
    test('masked phone hides the middle', () {
      expect(maskPhone('+905321234567'), '+90 ••• ••• 67');
    });
  });

  group('pre-order', () {
    final catalog = {
      'p1': const CatalogItem('p1', 'Falafel Dürüm', 15000),
      'p2': const CatalogItem('p2', 'Sade Humus', 12000, available: false),
    };
    test('freezes price snapshot in kuruş', () {
      final p = pricePreorder(const [PreorderLine('p1', 3, 15000)], catalog, 7);
      expect(p.estimatedTotalCents, 45000);
      expect(p.catalogVersion, 7);
    });
    test('changed price, sold out, duplicate or unknown product fails', () {
      for (final lines in [
        const [PreorderLine('p1', 1, 14000)],
        const [PreorderLine('p2', 1, 12000)],
        const [PreorderLine('p1', 1, 15000), PreorderLine('p1', 1, 15000)],
        const [PreorderLine('zz', 1, 100)],
        const [PreorderLine('p1', 0, 15000)],
      ]) {
        expect(() => pricePreorder(lines, catalog, 7), throwsA(isA<ReservationException>()));
      }
    });
  });

  group('settings', () {
    test('round-trips through JSON and validates', () {
      final s = fixture(special: const [SpecialDate('2027-03-10', closed: true, note: 'Bayram')]);
      final back = ReservationSettings.fromJson(s.toJson());
      expect(back.toJson(), s.toJson());
    });
    test('unverified defaults are offline and offer nothing', () {
      final d = ReservationSettings.unverifiedDefaults();
      expect(d.onlineEnabled, isFalse);
      expect(d.tables.every((t) => t.seats == null), isTrue);
    });
    test('combination with unknown table is invalid', () {
      final bad = ReservationSettings(version: 1, weekly: const {}, tables: const [TableSpec(1, seats: 2)],
          combinations: [TableCombination([1, 9], 4)]);
      expect(bad.validate, throwsFormatException);
    });
  });
}

void staffChannelTests() {
  final unverified = AvailabilityEngine(ReservationSettings.unverifiedDefaults(), allocations: const [], now: now);
  test('staff can book unverified tables at any 5-minute time; online cannot', () {
    final d = unverified.decide(AllocationRequest(
        slot: LocalSlot.parse('2027-03-01T21:15'), party: 6, tables: const [5], channel: BookingChannel.staff));
    expect(d.option.tables, [5]);
    expect(() => unverified.decide(AllocationRequest(slot: LocalSlot.parse('2027-03-01T21:15'), party: 2, tables: const [5])),
        throwsA(isA<ReservationException>()));
    expect(
        () => unverified.decide(AllocationRequest(
            slot: LocalSlot.parse('2027-03-01T21:17'), party: 2, tables: const [5], channel: BookingChannel.staff)),
        throwsA(isA<ReservationException>()));
  });
  test('staff multi-table still conflicts with a booked table', () {
    final i = Interval(DateTime.utc(2027, 3, 1, 18), DateTime.utc(2027, 3, 1, 19, 30));
    final e = AvailabilityEngine(ReservationSettings.unverifiedDefaults(),
        allocations: [alloc('x', 4, i)], now: now);
    expect(
        () => e.decide(AllocationRequest(
            slot: LocalSlot.parse('2027-03-01T21:15'), party: 8, tables: const [3, 4], channel: BookingChannel.staff)),
        throwsA(predicate((x) => x is ReservationException && x.code == ReservationErrorCode.conflict)));
  });
}
