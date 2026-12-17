# Reservation platform — plan, dependency map and status

Owner request 2026-12-18 (Istanbul): Claude continues the reservation work ChatGPT
started (PR #135) and redesigns both the customer page and the staff screens.
Spec: `NOHUT_RESERVATION_MASTER_SPEC.md` (this folder).

## What already exists (inspected 2026-12-17)

| Piece | Where | Status |
|---|---|---|
| Test-build pilot (volatile SQLite, loopback page) | `flutter_desktop/lib/reservation_pilot.dart`, `reservation_book.dart`, `assets/reservasyon/` | PR open (#135), test builds only |
| Cloud request inbox | `supabase/migrations/20261217204822..211730`, function `reservation-inbox` | **Deployed to production by ChatGPT** |
| Public page `/reservasyon/` and `/reservasyon/yonetim/` | separate repo, not reachable from this session | Deployed (per `INBOX.md`), not reviewed here |

Gaps against the spec: the cloud inbox is a second writer (not Windows
authoritative), hours/tables/overlap are hardcoded (Mon closed, 11–20, 5 tables,
90 min), pending requests hold nothing, and the phone-only status lookup reveals
whether a phone has a booking (§9). Fix for the last one is in
`supabase/migrations/20261218090000_reservation_status_requires_ref_and_phone.sql`
plus the edge function — **not applied; needs owner approval**.

## Dependency map

```
A1 shared rules (nohut_core/reservation_rules.dart)      ← done, tested
 ├─ A2 Windows reservation ledger in POS snapshot         ← check-in part done
 │   ├─ B1 Rezervasyonlar section on Windows (design v1)  ← design waiting for owner
 │   ├─ B2 Misafir Geldi → table order + pre-order        ← done, tested
 │   └─ B3 projection to phones (Personel/Yönetici)        ← needs sync contract
 ├─ A3 settings UI: verified seats, combos, hours         ← needs owner numbers
 └─ C1 cloud command inbox → Windows decides              ← replaces direct cloud confirm
     ├─ C2 public page v2 on the new design               ← design + host decision
     ├─ C3 customer notifications (web push / link)        ← no paid channel
     └─ C4 WhatsApp/SMS providers                          ← paid, owner approval
```

## Done in this branch

- `packages/nohut_core/lib/reservation_rules.dart`: configurable settings (no
  hardcoded hours or capacities; unverified tables never go online), Istanbul
  service clock, end-exclusive overlap with buffer, holds that expire, staff
  blocks (online-only or full), online quota for walk-ins, approved merges vs
  separate seating with consent, smart suggestions, all-or-nothing decision with
  conflicting table ids, separate state dimensions with a validated transition
  table (phone confirmation needs staff + "spoke to customer"; no-show only after
  grace; recovery needs a reason and a fresh allocation), phone/name
  normalisation, pre-order price snapshot in kuruş. 39 tests.
- `flutter_desktop/lib/reservation_checkin.dart`: `Misafir Geldi` opens the
  table order with the pre-order priced from the current menu (changed price
  stops and asks staff), exactly once; without pre-order the table is marked
  seated and the first order links to the reservation; live-table badge without
  guest identity. `Rezervasyona Bağla` attaches an already open bill (pre-order
  added as an extra batch, other-table seating recorded). 11 tests.
- Design v1 mockups: `/mnt/project-files/reservations/design-v1/` (customer 4
  steps, status page with notification switch, staff phone, Windows day book).

## Open owner decisions (spec §13)

1. Approve or reject design v1.
2. Physically verified seats per table and allowed combinations (3+4? 1+2?).
3. Opening hours, slot length, service duration, buffer, booking horizon.
4. Apply the privacy fix to production now?
5. Multi-table bill: one bill on the lowest table (current) or one bill per table.
6. Customer notifications: browser push on the status page (free) first; WhatsApp/SMS later (paid).
