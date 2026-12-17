# Nohut Falafel — Year-Round Reservation Platform & Nohut POS Integration

**Document type:** Implementation-ready master specification / AI engineering handoff  
**Status:** PLANNED ONLY — no website, database, paid service, production deployment or repository change is authorized by this document alone.  
**Date:** 17 December 2026 (Türkiye)  
**Owner:** Nohut Falafel  
**Language:** Engineering documentation in English; primary customer and staff interface in Turkish (TR), with Arabic and English options.  
**Scope:** All year, including Ramadan as an optional operating mode, not a Ramadan-only site.

## 0. Instructions to the implementing AI

Implement this specification only when the owner explicitly requests implementation. First inspect the actual current repositories, existing architecture, latest owner instructions (V6.0 or newer), active branches/PRs, CI results, Master Specification, `docs/cloud-sync/PROGRESS.md` and `GEMINI_PROGRESS.md` if present. Reuse current components and business rules; do not rebuild or break POS functions, menu, financial accounting or workforce features. Resolve conflicts in favor of the latest explicit owner decision. Report any unresolved choice before enabling it in production.

- Main POS: https://github.com/abdallahkhayroun00-crypto/Nohut_POS
- Existing public, view-only menu: https://nohutfalafel.github.io/qr-menu/
- Menu repository: https://github.com/nohutfalafel/qr-menu
- Proposed independent public reservation URL: **https://nohutfalafel.github.io/reservasyon/**. Use a dedicated reservation project/repository or equivalent routing after owner approval. The exact domain/path is a deployment decision; preserve the `/reservasyon/` public route. Do not change the existing QR menu repository or add ordering/payment to it without explicit authorization. The reservation site may display a read-only menu projection and accept optional pre-orders as part of a reservation.
- The owner can share the reservation link via WhatsApp, Instagram, QR codes, phone conversations and other channels. The link must be stable and mobile-friendly. Do not require account registration to reserve.
- Keep Windows offline-first and authoritative. Android Personel, Android Yönetici, iPhone PWAs and supported browser clients must share synchronized reservation information, subject to permission and connectivity.
- Do not invent real table availability, seating capacity, prices, photos, provider access, tests or deployment status.
- All demo/synthetic data must be isolated from production. Never enable paid messaging, destructive operations or production migrations without explicit authorization.
- Provide an implementation plan and dependency map first; coordinate work via existing GitHub process. Codex: backend, database, sync and financial integrity. Claude: web/Windows/mobile UX, dashboards and notifications. Gemini: independent QA, security, logic, analytics and regression. ChatGPT: requirements, coordination and independent review. Do not make duplicate changes or conflicting migrations. Where coordination is authorized, use project format: FROM / TO / STATUS / TASK / DEPENDENCY / EXPECTED INTERFACE / ACCEPTANCE CRITERIA / RELATED PR / EVIDENCE.
- Track Planned / In progress / Implemented / Tested / PR open / Merged / Deployed / Physically verified / Blocked separately. Record commit, tests, evidence and remaining tasks. Passing CI is not proof of production readiness.

## 1. Product goal and non-negotiable rules

A complete, interactive reservation experience for a small restaurant: customers reserve one or multiple available tables, optionally pre-order food without paying, submit their name and phone number, receive a confirmation request by WhatsApp and/or SMS, and confirm themselves or through a staff phone call. Staff manage reservations from Nohut POS. The customer can also make a guest reservation without an account.

**Must not:**

1. Require online payments, card details or deposits. All food is paid at the restaurant using established POS payment methods.
2. Treat an unconfirmed reservation or pre-order as revenue, a completed sale, a paid order or a cash movement.
3. Expose business accounts, customer phone numbers, names, order histories, employee identities, internal POS order values, or sensitive configuration on public endpoints.
4. Allow a customer to select, move, combine or claim a table already reserved, held, blocked or otherwise unavailable for the requested slot.
5. Let the public UI edit the permanent restaurant table layout. Customers may preview a feasible arrangement only.
6. Confirm a reservation without a trustworthy allocation decision from the authoritative system. Prevent concurrent conflicts in the final write, not merely in the frontend.
7. Assume a current live POS table is unavailable all day, or that an empty table now is available for a later reservation.
8. Require Ramadan mode for booking. Reservations work year-round.

## 2. Verified baseline: existing POS floor plan

The repository's default-branch source was inspected during the planning discussion. The layout currently defines **five tables**. The Windows source can persist changed coordinates; the deployed laptop's actual saved layout was not inspected. The public site must use a synchronized, validated layout snapshot, not a separate hard-coded production plan. During development the defaults below may be used as a fallback for display, explicitly marked if stale.

Source references:
- [Windows floor plan](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/blob/main/flutter_desktop/lib/floor_plan.dart)
- [Windows tables panel](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/blob/main/flutter_desktop/lib/tables_panel.dart)
- [Android Personel floor plan](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/blob/main/flutter_personel/lib/floor_plan_view.dart)
- [POS Master Spec v5.1](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/blob/main/docs/cloud-sync/NOHUT_POS_2.0_MASTER_SPEC_v5.1.md)
- [Cloud sync progress](https://github.com/abdallahkhayroun00-crypto/Nohut_POS/blob/main/docs/cloud-sync/PROGRESS.md)

The Windows `floorDefaults` geometry is normalized to a 0–1 coordinate system:

| Table | x | y | width | height | Chairs drawn in Windows (not verified physical capacity) |
|---|---:|---:|---:|---:|---:|
| Masa 1 | .456 | .130 | .143 | .135 | 2 |
| Masa 2 | .255 | .165 | .130 | .113 | 2 |
| Masa 3 | .265 | .424 | .343 | .174 | 5 |
| Masa 4 | .261 | .710 | .346 | .178 | 5 |
| Masa 5 | .032 | .676 | .076 | .148 | 2 |
| Drawn total | | | | | 16 |

**Important:** 16 chairs is inferred from the drawing, not confirmed physical seating capacity. The Android view omits some drawn chairs to avoid visual overlap on small screens. Do not infer actual capacity from chair icons. Staff must verify each table's actual seat count and approved combined capacities before opening public availability. Keep capacity configurable.

- Masa 2 is upper left of Masa 1. Masa 3 and Masa 4 are larger tables in the middle/lower area. Masa 5 is a small table at the lower left.
- Existing room divider runs at y=.333 with doorway between x=.118 and x=.221; entrance rectangle (.118,.274,.103,.15). Preserve `KAPI`, safe passage and `OTURMA ALANI`.
- Windows plan aspect ratio is 1075:640; the phone version crops excess right-side space and adapts touch targets.
- Existing POS distinguishes empty/busy/paid. Reservation availability is a separate date/time overlay, not a replacement for active-order status.
- Existing staff layout editing supports moving tables and placement validation. Extend it carefully only if required to manage verified capacities, combinations, online visibility and customer-facing arrangement presets. Retain existing saved coordinates and table IDs.

## 3. Customer public website

### 3.1 Information architecture and visual design

Public route: `/reservasyon/`. Deep links are separate, protected routes for reservation management, confirmation and group menu selection. Keep it independent of the current view-only QR menu.

Primary view flow:
1. **Rezervasyon Yap** — select date, service time and guest count.
2. **Masa Seçimi** — see interactive real floor plan and choose feasible available table(s).
3. **Ön Sipariş (İsteğe Bağlı)** — optionally select items/customizations, quantities and estimated total, no payment.
4. **Bilgiler** — sign in, create an account or continue as guest; full name and phone required.
5. **Kontrol ve Rezervasyon Talebi** — final summary, contact channel and terms.
6. **Onay Bekleniyor** — show reservation reference and secure management link, and send confirmation request.
7. **Rezervasyon Onaylandı** — after successful customer or manual phone confirmation; show details, location, reminder and optional calendar action.

Allow backwards navigation and retain selections in the current flow. Recheck availability and price before submission; never rely on stale client state. Preserve draft only as needed, do not persist unnecessary personal data client-side.

Design: authentic Nohut Falafel logo, warm cream background, green accents, real product photography, clear Turkish labels, accessible text/contrast, responsive native-feeling controls, simple checkout without distracting copy. Ramadan theme (optional) adds tasteful seasonal accents and iftar context but must not change core navigation. Use original assets from authorized source, not substitute dish photographs or invented prices. Support Turkish by default; Arabic (RTL) and English with translations. Prefer large tap targets and phone-first layout; test both dark/light where appropriate, small Android/iPhone, tablet and desktop. Do not turn the reservation experience into a general takeaway/delivery checkout.

### 3.2 Date and service availability

- Date and time/session selection: support regular service, configurable sessions, durations, buffers and capacity. Ramadan iftar is a special mode using verified local Sakarya times/configuration and daily schedules; account for changes per date. No guessed prayer times.
- Configure opening hours, closed dates, special events, booking horizon, lead times, last booking time, pre-order deadline, late-arrival grace period and confirmation expiry.
- Show live availability for the requested date/session. Explain availability in plain labels, and refresh after customer selection, date/time change, staff update, hold expiry and cancellation.
- Enforce party size and seating capacity. If no valid option, suggest alternative times/dates or waitlist.
- Permit manager reserving a configurable proportion of tables for walk-ins; never overbook. Separate online-visible capacity from internal operational capacity.

### 3.3 Interactive table map and multi-table reservation

The customer can select by tapping the actual floor-map table itself. Provide an equivalent accessible list/keyboard alternative. This is not a static drawing or merely a form with table numbers.

Customer-facing states:
- `Müsait` — available, selectable (green).
- `Seçildi` — selected (strong green or gold, with check).
- `Onay Bekliyor` / `Geçici Olarak Ayrıldı` — held, not selectable.
- `Rezerve` — reserved, not selectable.
- `Uygun Değil` / `Bloke` — unavailable, not selectable.
- In operational POS views, retain the existing active-order/paid status without leaking it to the public.
Use text/icons in addition to colors. Public display MUST NOT show the occupying customer's identity.

**One or multiple tables**:
- Permit one or several available tables in one reservation, subject to configuration, actual capacity and staff-approved combination rules.
- Smart suggestion (`Akıllı Masa Önerisi`): evaluate party size, available capacities, adjacency/feasible arrangement, avoid wasting unnecessarily large tables; present one or more valid options. Customer can select manually.
- If customer selects two compatible available tables and presses `Masaları Birlikte Rezerve Et`, show a clear interactive arrangement preview. Where physically feasible and staff-approved, animate the tables moving beside one another into a combined setup, with chair arrangement and total approved capacity. The user may undo/reselect (`Masaları Ayır`).
- Distinguish **multi-table allocation** (multiple table IDs under one reservation) from **physical merge arrangement** (an approved setup). Do not permanently overwrite table coordinates or merge IDs. If non-adjacent tables are offered as separate seating for one group, explain that clearly and require explicit consent; do not imply a physical merge.
- Do not allow reserved/held/blocked/unavailable tables to be selected, moved or used in a merge; do not move an unrelated table, obstruct the doorway or create overlap. Only approved combinations and arrangement presets can be offered.
- An example of a supported combination to investigate: Masa 1 + Masa 2 or Masa 3 + Masa 4. These are candidates based on default location, not owner-approved combinations. Verify feasibility and actual combined seat capacity; combination capacity may be less than sum when chairs are removed.
- One reservation reference, one party count, one confirmation workflow, shared pre-order, multiple table allocations. All selected tables must be claimed atomically or none claimed. When one becomes unavailable before submission, explain which and prompt for a new selection.
- POS must show related tables together (shared reservation number and grouping indication). Staff can change/release/reassign with transactional revalidation and audit history.
- Staff may upload genuine table/location photos and configure seating features (optional). No customer can rearrange the permanent map.

### 3.4 Customer identity

Offer:
- **Giriş Yap** — existing account.
- **Hesap Oluştur** — voluntary customer account; secure authentication and phone verification.
- **Misafir Olarak Devam Et** — no account needed, equally able to reserve, optionally pre-order, confirm, manage and cancel according to policy.

Required for both account and guest: `Ad Soyad` (full name), `Telefon Numarası` (validated, normalized international number; Türkiye-friendly +90 default, accept legitimate international numbers). Optional reservation note and special requests (e.g., child chair, accessibility needs, allergies). Minimize data; never require payment details, date of birth or an unrelated identity document.

Customer authentication is separate from employee/manager authentication. Customer accounts must not gain POS roles, employee data or internal application access. Existing accounts may prefill verified details, but allow changes with verification as appropriate. Provide privacy notice and separate optional marketing opt-in; booking must not depend on marketing consent. No invented passwords/PINs or unnecessary account friction.

### 3.5 Optional pre-order (no payment)

- Customers may skip the pre-order completely. Display current real menu and campaigns with approved prices, pictures, category order and available product customizations, using a safe read-only menu projection from the authoritative catalog/approved QR menu data.
- Support quantities, removable ingredients and add-ons, combinations, notes, category navigation, basket and estimated total. Clearly label `Ön Sipariş` and `Restoranda Ödeme — Online ödeme alınmaz`.
- Support daily product capacity/availability, seasonal/regular campaigns, sold-out status, stock constraints, prep cutoffs, allergen info only from verified data. Do not guarantee allergen-free preparation; staff reviews special requests.
- Freeze confirmed price/version and modifiers; changes before confirmation or requested edits must show price difference and require explicit agreement. Preserve history. Never rewrite actual past invoices or financial reports.
- Allow adding/editing/removing pre-order items until configured cutoff, subject to product availability and staff acceptance when preparation started.
- **Group pre-order** (optional advanced feature): reservation organizer sends restricted, expiring invite links; each participant selects only their portion. Organizer views group progress, can consolidate, revoke invites and submit changes. No payment, no access to others' private phone/name/management tokens. Preserve participant/item attribution for split payment at POS.
- Optional sharing menus for 2/4/6 people and Ramadan menus controlled by manager, not hard-coded.
- On reservation receipt, pre-order is only a planning record; on confirmation it becomes an eligible preparation request subject to service policy. On arrival it converts to an open POS order exactly once through the normal workflow. Staff can add products; final payment is at restaurant via regular POS.

## 4. Confirmation, notification and contact workflow

### 4.1 Main process

1. Customer submits reservation request.
2. Authority validates availability and creates request with a temporary allocation/hold where appropriate. If Windows cannot validate, clearly display pending review with no guaranteed booking; do not tell customer the seat is secured until authoritative acceptance.
3. Send confirmation request via chosen/available **WhatsApp, SMS, or both**, according to manager/channel configuration and consent. In manual mode, create a staff task and allow sending from POS.
4. Customer confirms through:
   - approved WhatsApp interactive reply such as `Onaylıyorum` (via official provider/API with authenticated webhook), OR
   - secure confirmation link in WhatsApp/SMS opening a page with a clear confirmation button, OR
   - phone call by staff: `Müşteriyi Ara` and then `Telefon ile Onayla` after actual verbal confirmation.
5. Atomically confirm reservation if still valid and held/available. Release expired/rejected holds. Send confirmation notice.
6. Notify staff and prepare eligible advance orders; send configurable reminder before service.
7. Customer arrives; staff checks in and converts pre-order to normal POS table order.
8. Set completed only after operational completion according to POS rules; payment is recorded by the normal sale process.

One confirmation path must not create another reservation or duplicate message/order. Confirmation is idempotent and audited. A read receipt or message delivery is NOT a confirmation. A staff click must record who authorized it, which method, timestamp, and optionally call notes. Never mark successful message delivery or customer response unless evidence exists. For manual confirmation, the staff must explicitly confirm they spoke to the customer; do not auto-confirm merely because a call button was pressed.

### 4.2 Message templates (Turkish examples, placeholders only)

Confirmation request:
> Merhaba {ad}, Nohut Falafel rezervasyon talebinizi aldık. Tarih: {tarih}, saat: {saat}, kişi: {kisi}, masa: {masalar}, rezervasyon no: {referans}. Lütfen {son_onay_zamani} tarihine kadar rezervasyonunuzu onaylayın. {guvenli_link}

Actions where supported: `Onaylıyorum`, `Rezervasyonumu Görüntüle`, `İptal Et`. Otherwise use secure links.
Confirmation notice:
> Rezervasyonunuz onaylandı. {tarih} {saat}, {kisi} kişi. Rezervasyon no: {referans}. Sizi bekliyoruz!
Reminder, modification, cancellation, expiration and waitlist-offer templates should also be configurable. Avoid personal data in URL parameters, anonymous notifications, unnecessary message content or marketing embedded in operational notifications.

### 4.3 Channels, fallback and monitoring

- Manual WhatsApp/WhatsApp Business app: staff opens pre-filled approved message then sends manually; cannot claim automated delivery/inbound integration. Phone call and manual logging supported even when API unavailable.
- Automated WhatsApp: integrate only approved official business API/provider. Verify current availability, eligibility, template approvals, customer opt-in rules, pricing and webhook requirements before activation. No unauthorized WhatsApp automation, scraping or bulk spam.
- Automated SMS: approved SMS provider, delivery tracking where available, signed secure confirmation link. Verify local Turkish sender/consent/operational requirements. SMS cost and vendor not assumed.
- Configurable preference: WhatsApp, SMS, both, or staff contact. If automatic sends fail, show failure/retry/manual contact task. In both-channel mode deduplicate confirmation logic, avoid repetitive reminders.
- Notifications status lifecycle separate from reservation status: queued, sent, delivered, read (only if supported), failed, cancelled; inbound response logged securely. Retry with bounded backoff, idempotency, provider rate limits, dead-letter/manual review.
- Re-send confirmation prompt, configurable reminder schedule, expiry warnings, missed calls and follow-up `Ulaşılamadı` / `Tekrar Aranacak`. Staff can call manually and record reason. Expired holds release under defined policy; late confirmations must not steal other bookings.
- Track operational message costs by channel if provider supplies actual billing; no activation of paid services without explicit owner approval.

## 5. Customer management page

Every customer (guest or registered) receives a protected, opaque, unguessable and revocable management link. Use expiring, scoped tokens, secure storage/hash, rate limits and re-verification for sensitive changes; protect against enumeration, link sharing and replay. Avoid exposing tokens in logs, analytics, referrers or third-party content.

Features:
- View date/time, people, reserved table(s), reservation status and pre-order summary/estimated total.
- Confirm request, edit contact details with verification, edit guest count and table allocation subject to capacity, edit pre-order before cutoff, cancel according to policy.
- Display change/cancellation deadlines and consequences; audit every modification and notify both customer and POS.
- Add calendar event; directions to the verified restaurant location; show reservation reference or secure QR for check-in. QR does not contain personal data or confer staff permissions.
- Optional countdown to verified iftar time during Ramadan; regular mode displays service time.
- Optional group invite and group pre-order; distinguish scoped invite link from private management link.
- Optional after-visit feedback; account features include reservation history, favorites, repeat reservation, past orders if authorized, loyalty and campaigns, profile/account deletion and privacy controls. Keep year-round account not limited to Ramadan; optional marketing/loyalty is a later release.

## 6. Nohut POS: reservation control center

Add an independent `Rezervasyonlar` section in the existing POS navigation, integrated into `Masalar ve Siparişler` and existing `Menü`, `Bildirimler`, reporting and permissions. Do not duplicate menu, table layout, cash register, authentication, workforce or financial logic. Dashboard remains first page where required by V6 owner decisions.

### 6.1 Navigation and views

| Module | Requirements |
|---|---|
| Genel Bakış | Today's date/session, reservation party totals, confirmed/pending guests, held/available tables, occupancy, pre-order quantities, check-ins, attention items and upcoming service |
| Rezervasyon Takvimi | Day/week/month view, date navigation, accurate occupied/held/blocked capacity by slot, click day to filter list and map; closed dates, special hours, alternate time suggestions |
| Masa Planı | Existing real floor plan with reservation overlay for selected date and slot; view/reassign/allocate/release, grouped multi-table highlights; switch to live active order view without conflation |
| Rezervasyon Listesi | Search by reference, name/phone (authorized staff), date/session, source, status, confirmation channel, assigned table and pre-order; sorting, filters; proper pagination |
| Ön Siparişler | Per-reservation details and group items; review and permitted edits, price history, cutoff and prep status |
| Mutfak Hazırlığı | Aggregated product counts, table-based prep order, prep deadlines, production status, stock forecast, print lists |
| Onay Merkezi | Pending confirmations, sent/failed notification status, manual contact actions, customer response, expiry countdown, call history |
| Bekleme Listesi | Queue for sold-out slot, suitable next offer, time-limited offer, expiry and next guest; no guaranteed seat until confirmed allocation |
| Müşteriler | Authorized access to guest/account records and history; privacy controls, duplicate screening, preferences; no employee access to unnecessary records |
| Bildirimler | Reuse existing notification infrastructure, read/unread and permission scopes, message log and actions |
| Raporlar | Reservation, attendance, capacity, pre-order forecast vs actual sale, cancellation/no-show, source/channel and costs; export only with permission |
| Ayarlar | Operating modes, availability, capacity, approved layouts/combination presets, channel policy, deadlines, staff rights, privacy, feature toggles |

Show actual figures, not decorative dashboards; include date/time and data freshness. For narrow windows/phone use responsive cards, dialogs, toasts, bottom sheets consistent with existing POS UX. Polish loading, empty, offline, error, success and permission states. Use existing architecture for browser, Android and PWA; avoid exposing Windows-only sync/backup administration.

### 6.2 Staff operations

`+ Yeni Rezervasyon` supports in-person, phone, WhatsApp, Instagram and other manual bookings with the same validation/rules as website. Record source, customer name, phone, date/time/session, guests, one or several tables, optional pre-order, notes, contact preference, confirmation status and staff identity.

Inside reservation details:
- `Müşteriyi Ara` (phone action), `WhatsApp Gönder`, `SMS Gönder`, `Onayı Tekrar İste`.
- `Telefon ile Onayla` with audited verbal confirmation, `Ulaşılamadı`, `Tekrar Aranacak`.
- `Rezervasyonu Düzenle`, `Masa Değiştir`, `Masaları Birlikte Rezerve Et`, `Masaları Ayır`, `Ön Siparişi Düzenle`.
- `Online Rezervasyona Kapat`, `Masa Bloke Et` for a specified time/date or configuration; do not cancel existing bookings implicitly.
- `Misafir Geldi`, `Siparişe Dönüştür`, `Gelmedi`, `İptal Et`.
- Print/reprint reservation summary or kitchen ticket with reference, table(s), time/session and relevant products; don't print unnecessary phone numbers. Use current printer setup (Xprinter XP-237B / supported configured formats) and robust existing print job tracking.
- Show original request, modifications, confirmation method, staff attribution, messages, item changes, assigned table history, check-in, conversion and audit timeline.
- Warn on concurrent changes; require revalidation before committing. Do not silently overwrite a later modification.

### 6.3 States and transition model

Use separate state dimensions instead of conflating booking, prep, messaging and payment.

| Domain | Example states |
|---|---|
| Reservation | Requested, PendingAuthority, AwaitingConfirmation, Confirmed, CheckedIn, Completed, Cancelled, Expired, NoShow, Rejected |
| Allocation | Tentative hold, Confirmed, Released, Blocked; each table/slot |
| Contact follow-up | Not contacted, queued, requested, unreachable, retry scheduled, customer replied, verbally confirmed |
| Pre-order | None, Draft, Submitted, Accepted, Preparing, Ready, Converted, Cancelled |
| Sales/payment | Existing POS rules only; open, due, partially paid, paid, voided etc. |
| Waitlist | Waiting, OfferHeld, Accepted, Expired, Withdrawn |

Turkish labels: `Talep Alındı`, `İşlem Bekliyor`, `Onay Bekliyor`, `Onaylandı`, `Hazırlanıyor`, `Hazır`, `Misafir Geldi`, `Siparişe Dönüştürüldü`, `Tamamlandı`, `İptal Edildi`, `Onay Süresi Doldu`, `Gelmedi`, `Ulaşılamadı`, `Tekrar Aranacak`. Reply text or UI display is not itself authoritative.

Require validated state transition table. Confirm only if eligible allocation exists; expiry/cancellation frees allocations transactionally; arrival cannot happen for cancelled/expired/rejected without explicit authorized recovery and renewed valid availability; conversion exactly once; never roll back financial effects by deleting reservations. Staff corrections use reason, old/new state and audit evidence. Late arrivals have configurable grace; staff can keep hold explicitly under policy. Prevent automatic cancellation that would conflict with already arrived guests or active orders.

### 6.4 Kitchen preparation and print

- Confirmed, eligible, non-cancelled pre-orders feed `Mutfak Hazırlığı`. Pending/unconfirmed may appear separately as forecast ONLY, not instruction to cook.
- Aggregate per item/variant/modifier and slot/day; display requested qty, prepared qty, remaining and changes/cancellations. Preserve table group and participant notes where necessary.
- Prep by table or batch with timing based on service time and configured lead times; staff mark preparing/ready, receive change notification; design for the concentrated Ramadan iftar workload.
- Print aggregate kitchen list and individual prep tickets for table groups, optional print on authorized events. Prevent duplicate production instructions on retries, with explicit reprint markings.
- Daily limited stock, sold-out products, shortage alerts, stock forecasts and wasted-prep reporting. Handle changes after prep cutoff manually; no promise of cancellation without honoring policy.
- On arrival: search by reference/name/phone (authorized), QR scan or manual check-in. Convert accepted pre-order to normal POS table order idempotently, linking every allocation to the reservation group. Use existing order APIs; do not create independent financial ledger. Determine compatibility of single group order vs existing table-bound order model before implementation; if separate linked orders are required, document allocation and split/transfer rules.
- Staff may add regular items, use current payment methods (Nakit, Kart, existing mixed/split payment features), per-person receipt where supported, and close normally. No payment during online reservation.

### 6.5 Reservation-specific permissions

Integrate granular permissions with existing owner MFA, secure login/activation, trusted-device PIN and RBAC. Suggested capability set (adapt naming to current repo):
`reservations.view`, `reservations.create`, `reservations.edit`, `reservations.confirm_phone`, `reservations.cancel`, `reservations.checkin`, `reservations.convert_order`, `reservations.messages.send`, `reservations.kitchen.prepare`, `reservations.layout.manage`, `reservations.settings.manage`, `reservations.reports.view`, `reservations.customer_contact.view`, `reservations.audit.view`.

Staff can do operational tasks only if granted; management configuration, reports, personal-data access and sensitive corrections are restricted. Owner-only controls for provider credentials and paid service activation. Preserve Windows-only sync/backup administration. Customer sign-in scopes are distinct from staff scopes.

## 7. Year-round operation and Ramadan mode

General settings must be configurable from authorized POS manager controls:
- `Online Rezervasyon`, `Misafir Rezervasyonu`, `Müşteri Hesapları`, `Masa Seçimi`, `Çoklu Masa`, `Ön Sipariş`, `Grup Siparişi`, `Bekleme Listesi`, `QR Check-in`, `WhatsApp Bildirimleri`, `SMS Bildirimleri`, `Otomatik Hatırlatma`, `Müşteri Değerlendirmesi`, `Sadakat Programı`.
- Business hours, timezone Europe/Istanbul, sessions, reservation duration/buffer, horizon, daily limits, online vs walk-in quota, table capacity and approved combinations, special closure, minimum/maximum group size.
- Confirmation hold duration and grace period; reminder schedule and fallback rules; pre-order edit/cancel cutoff; configurable waitlist hold. Numbers must be owner-approved, not silently hard-coded.
- `Ramazan Modu` switches seasonal theme, verified daily iftar session times, special menus, group offerings, optional iftar countdown, concentrated prep dashboard/printing and reminders. Regular bookings remain available according to configured hours, including after Ramadan.
- Disable new online requests for particular date/time if needed without losing existing reservations. Display clear closed/fully booked message and alternatives.
- Manual overrides cannot bypass conflicts or alter history without audited correction. No bulk cancellation by changing configuration.

## 8. Architecture, data model and synchronization

### 8.1 Fit existing Windows-authoritative system

Existing architectural constraint: Windows POS local SQLite remains the single authoritative transactional writer; Supabase is a verified versioned projection + authenticated command inbox, not an independently writable business master. Review current actual branch before implementation. Adapt reservation operations to this architecture; do not introduce dual-master conflicts.

Proposed flow:
```text
Public /reservasyon/ (static/mobile UI)
        |
        v
Safe public reservation service / approved Supabase Edge/API layer
        | public sanitized availability + scoped customer operations
        | authenticated validated idempotent request/command
        v
Supabase command inbox + versioned read projections
        |
        v
Windows POS (authoritative SQLite transactions)
        | validate, allocate, confirm, modify, expire, convert
        | durable outbox / projection sync / audit
        v
POS Windows / Android Personel / Android Yönetici / iPhone PWA / Browser
        |
        v
Authorized message worker and existing kitchen / sales / receipt systems
```
The exact worker placement and deployment are engineering decisions aligned with Windows-only administration and owner approval. A public untrusted browser never receives service-role keys, private POS state or direct unrestricted table writes.

Offline behavior:
- If Windows cannot validate a new allocation, accept a pending request only if clearly not a confirmed booking and policy allows it; alternatively temporarily pause online booking. Show last update/freshness and retry. Never offer a guaranteed seat based on stale projection.
- Staff can work offline using existing authoritative local state; queued website requests will be validated in order upon reconnection. Conflicting requests are rejected or moved to alternative options/waitlist, not silently confirmed.
- Atomic transaction in local authority for all selected allocations, idempotent event and request receipts, reservation state and outbox event. Deduplicate client retries, messaging callbacks, expiry jobs and POS conversion. Use stable IDs, versions, authority epoch and existing sync semantics.
- On reconnect, reconcile projection checkpoints, command status, held/expired allocations and message tasks. No silent data loss, no direct cloud admin from customer/staff mobile. Test rollback/recovery and preserve backup/encryption.

### 8.2 Proposed domain model (conceptual, NOT executable SQL)

Reuse existing POS table IDs, product IDs/versions, staff identity and catalog systems. Adapt entity naming to repo. Add only the minimum entities necessary; migration plan and tests required.

| Entity | Core data/constraints |
|---|---|
| Reservation | Stable ID + public reference, restaurant ID, service slot/date/timezone, party size, guest/account ref, required contact snapshot, status, source, version, confirmation deadline, notes, created/updated timestamps |
| Reservation table allocations | Reservation ID, stable table ID, start/end time, state, expiry, arrangement/group ID; no conflicting active interval for same table; all-or-nothing multi-table assignment |
| Layout / combination policy | Existing layout version, verified capacities, online visibility, approved combos, configured combined capacity, arrangement geometry and constraint checks |
| Customer / guest contact | Minimal verified contact fields, protected customer identity reference if registered, consent/notice history as required; separate from staff auth |
| Pre-order + items | Reservation ID, catalog version and price snapshot, quantities/options, estimated total, prep state, optional participant ref, revision history; no payment ledger |
| Group invite | Scoped hashed token, limited participant permissions, expiry/revocation, no broad reservation access |
| Confirmation / contact log | Method, verified actor, timestamp, result, staff notes, request/delivery ref; append-only principle |
| Notification jobs/events | Channel, template, dedupe key, delivery and retry state, provider message reference, minimal necessary payload, consent basis/policy |
| Waitlist | Slot, party size, verified contact, queue priority/time, offer expiry, allocation link |
| Service settings | Weekly hours, special dates, sessions, quotas, deadlines, Ramadan mode, provider toggles, version |
| Audit events | Actor, source, action, old/new values (redact/limit personal data), reason, timestamp, entity version, request ID |
| Conversion link | Reservation/group ID and POS order ID(s), unique idempotency guard, conversion snapshot and result |

Store currency using existing integer minor-unit conventions. Dates use correct service timezone and UTC instants for storage. Avoid double-counting combined tables/party guests. Do not invent assumed current Supabase schema or migration IDs.

Availability must consider confirmed reservations, valid holds, staff blocks, schedule/quotas, approved party size, and existing active orders overlapping service where relevant. For time intervals, adopt a documented end-exclusive overlap rule and buffers. Enforce exclusivity transactionally at authority. Example: simultaneous requests for Masa 3 + 4 vs Masa 4 cannot both succeed for overlapping time.

### 8.3 Public/authorized interfaces (logical contract)

Implement using existing API/command conventions after audit, not necessarily literal URLs.
- Public read: restaurant configuration, sanitized layout/version, slot availability, approved combinations, product and offer projection. Return no personal or financial internal data.
- Create reservation request: idempotency key, slot, party count, table IDs/arrangement, optional pre-order, name/phone, consent/channel preference, layout and menu version; return request/ref and truthful current status.
- Secure scoped customer actions: verify/confirm, view, change, cancel, group invite/participant menu; server-side token validation and rate limits.
- Staff: list/summary, detail, create/update/reassign/release, hold/block, phone confirm, notification actions, kitchen preparation/print, check-in, conversion, reports, settings by permission.
- Provider webhooks: signature/authentication, replay protection, expected reservation and message IDs, strict allowlist, idempotent inbound response handling. Validate that confirmation originates from expected verified contact/channel.
- Return structured error codes for stale data, conflict, invalid capacity/arrangement, closed slot, expired hold, unauthorized, product changed/sold out, sync pending, delivery failure. UI should give practical recovery.

## 9. Security, privacy and reliability

- Use existing secure authentication and RLS patterns. Deny by default; enforce permission in backend, not just hiding UI; separate customer and staff identities, and public vs private projections.
- Keep secrets server-side including provider tokens, webhooks and service roles; no credentials in git, frontend, chat logs or analytics. Never copy production personal data into synthetic testing.
- Public booking risk controls: validated inputs, per-IP/contact/account throttling, anti-bot checks if needed, verification, max outstanding holds, replay protection, abuse monitoring and staff resolution. Do not disclose private booking existence in public lookups.
- Use scoped/expiring hashed confirmation/management tokens; revoke old tokens on protected identity changes or cancellation as appropriate. Avoid exposing sensitive links to third-party analytics/referrer headers. Account history visible only to that account's verified owner; guest access only scoped.
- KVKK/privacy obligations: clear privacy notice, minimal data, purpose separation, retention policy and access/deletion process; separate promotional consent; obtain owner/legal review before production. Do not treat this document as legal advice or claim compliance without review.
- Audit all confirmations, calls, cancellations, allocations, material edits, pre-order conversion and provider events. Protect logs from tampering; redact or minimize PII. Backup and recovery follow existing encrypted Windows-only scheme, with appropriate retention and restore verification.
- Synchronization freshness metrics, failed command alerts, pending messages, delivery failures, conflict and expiry audit. Handling stale or offline must be explicit in UI; never show fabricated completion.
- Test accessibility, localization, input validation, network failure, retries, concurrency and production-safe monitoring.

## 10. Reporting and marketing

Reservation dashboard reports by day, week, month, selected period and Ramadan:
- Count by status, channel/source, reservation vs walk-in, confirmed/actual guests, occupancy by time/area/table, capacity utilization and `Yoğunluk Haritası`.
- Cancellation rate, no-show rate, confirmation success/time/channel/failure, booking lead time, service timing and seat utilization; define denominators and avoid duplicate multi-table party counts.
- Pre-orders and product/variant demand, prep completion, shortages, wasted food after late cancellations; expected pre-order value **separated** from actual linked sale results and verified actual message charges.
- Actual sales, average spend per guest when available, actual conversion and receipt linkage; no fake revenue, reconcile against existing POS totals.
- Export and printing restricted by permissions, no unnecessary personal-data inclusion; respect existing reports and historical wage/commission/financial rules.

Marketing options (later, owner-controlled): direct reservation link in Instagram Bio, WhatsApp Business, in-store QR poster, optional Google Business Profile booking link if supported, available-table stories based on real inventory, verified group offers and post-visit feedback. Loyalty/favorites/campaigns only after separate privacy and commercial policy approval. Do not automatically send marketing messages to reservation contacts.

## 11. Delivery roadmap

### Phase A — discovery and contracts
Review repo/docs/PRs, identify existing table/menu/order/notification/permission structures, verify physical layout + capacities/combination arrangements, decide service/confirmation/cancellation rules and public route; produce data inventory/API and transition contracts. No destructive operations.

### Phase B — minimum viable year-round booking
Independent reservation site, real responsive table layout, slot availability, capacity rules, multiple available table allocation, guest/account flow, required identity, basic secure management links, manual staff reservations and confirmations, POS calendar/list/map and audited authoritative writes, offline/stale behavior. No payment.

### Phase C — communications and pre-order
Manual and approved automated WhatsApp/SMS adapters, confirmation links/callbacks, retries and reminders, optional pre-order using real catalog, price snapshot, prep screen and printing. Add check-in and idempotent POS conversion and payment integrity tests. Do not activate paid channels without approval.

### Phase D — Ramadan mode and advanced experiences
Verified iftar timing/special hours, seasonal menus/theme, multi-table arrangement animation, optimized kitchen workflow, waitlist offers, group invites/pre-order, customer calendar/directions/QR check-in, responsive staff clients, account management and reporting.

### Phase E — independent QA and rollout
Synthetic testing, review security/privacy, audit financial reconciliation/cross-client regression, CI, staging/UAT on Windows + Android + iPhone/browser, real layout walkthrough and printer verification. Backup/recovery check before production changes, owner approval, reversible deploy with feature flags and rollback. After deployment, physically verify in restaurant. Optional loyalty and marketing only after core reliability.

Core acceptance includes multi-table interactive visual selection and all-or-nothing allocations; an animation/preset may be delivered after core allocation, but must not be represented as implemented until complete.

## 12. Acceptance criteria and test matrix

All features require evidence (test logs, screenshots, commits or manual test record). Use synthetic people and messages.

| Scenario | Expected behavior |
|---|---|
| Guest booking without account | Requires valid full name and phone, no account/password needed, optional pre-order and valid table allocation |
| Registered booking | Customer account authenticates separately from employees; same reservation functionality, private history |
| Real map | Five verified default table rectangles and doorway match code; live saved-layout version is used when available; mobile/desktop accessible |
| Select table(s) | Only available tables selectable for chosen slot; reserved/held/blocked table cannot be added, moved or merged |
| Multi-table valid | One reference, party, confirmation and pre-order; approved combined capacity/preview; all tables claimed atomically |
| Multi-table invalid | Disallowed physical setup/overlap/door obstruction or insufficient capacity rejected; no partially held tables |
| Concurrent customers | Two requests overlapping on one table cannot both obtain conflicting allocation |
| Date change | Recompute slot availability, candidate arrangements and menu limits; stale selection explicitly rejected |
| Year-round | Works for ordinary dates without Ramadan mode; correct service hours and settings |
| Ramadan | Verified daily iftar slot and optional theme, prep batch and reminders; no guesses |
| No pre-order | Reservation succeeds without ordering or payment |
| Pre-order | Real catalog, quantities/customizations, price snapshot, no online payment and no early revenue |
| Product changed/sold out | Customer/staff receive clear conflict and agree to revised item or remove it; no silent price manipulation |
| WhatsApp confirmation | Official provider callback or secure link confirms valid eligible request once; no false status on delivery/read |
| SMS confirmation | Secure link confirms if eligible; invalid/expired/replayed token cannot claim table |
| Both channels | Same reference, idempotent confirmation, no duplicate booking |
| Manual call | Authorized employee records actual verbal confirmation with timestamp/method/audit; pressing call alone is insufficient |
| Message failure | Honest failed state, retry/fallback/manual contact; no invented delivery or automatic paid activation |
| Hold expiry/cancel | Allocation released transactionally; waitlist may be offered if suitable; stale link cannot steal slot |
| Guest edits | Secure management link scopes access; revalidate availability and cutoff; notify material changes |
| Group invite | Participant sees only scoped task, not private customer data; organizer can consolidate; revoke/expire |
| Staff manual create | Same conflict/capacity validation, optional pre-order, source/actor captured |
| Move/block | Staff-only, validated, audited; cannot silently displace another guest or invalidate existing booking |
| Kitchen | Only eligible confirmed prep jobs included, changes/cancel handled, no duplicate printing on retry |
| Check-in & conversion | Exactly once, linked IDs, normal POS order/payment; repeat request no duplicate sale |
| Finance | Reservation forecasts isolated from real sales/cash; linked order paid as usual; actual totals reconcile |
| Offline Windows | No definitive cloud confirmation when authority is untrusted; pending/paused clearly shown; safe reconciliation |
| Permissions | Public cannot read names/phone/internal values; staff denied unauthorized operations; customer cannot escalate |
| Security | Token enumeration/replay, webhook tampering, spam/holds, malicious input, RLS and privacy tested |
| Reports | Accurate unique party counts, table occupancy, statuses, no-show and forecast vs actual; export restrictions |
| Regression | Existing QR menu unchanged, POS orders/payments, workforce, wage history, reports, backup and sync still work |
| UI | Responsive real layout and localized text, usable touch targets, clear empty/loading/offline/error/success states |
| Deployment | CI/staging/production/physical verification distinct, owner-approved provider activation, reversible migration/deployment |

## 13. Owner decisions still to verify before production

The following are deliberately configurable or open; do not assume final decisions:
- Physically verified table capacities, adjacency, allowed rearrangements and combined capacities; current saved Windows floor layout/version.
- Exact public host/repository for `/reservasyon/`; proposed `https://nohutfalafel.github.io/reservasyon/`. Existing QR menu remains unchanged unless explicitly requested.
- Booking intervals/service duration, buffer, online vs walk-in capacity, closure hours, maximum party and booking horizon.
- Confirmation deadline, late grace, cancellation and pre-order cutoffs; whether staff approval is additionally needed after customer confirmation.
- WhatsApp/SMS provider, permissions, template approval, consent, message budget and manual-only fallback; no paid activation without approval.
- Auth method and guest token policy, data retention/privacy review, optional account/loyalty marketing rules.
- Ramadan hours, verified Sakarya iftar times, menu/campaigns, kitchen prep policy and staff permissions.
- Exact integration with existing table-bound order model for multi-table group conversion, print jobs, linked allocation/receipt behavior.
- Whether to allow non-adjacent tables as separate seating within a single reservation (never physically merge incompatible tables).

## 14. Definition of done

A customer can open a shared year-round `/reservasyon/` link, choose a date/time and guest count, interactively select available table(s) and see approved combination preview, optionally order real menu items without paying, book with an account or as a guest using full name and phone, receive the chosen confirmation contact, confirm securely or be confirmed by an authorized employee after a call, and manage the reservation. Staff can manage all requests, floor allocation, calendar, confirmation/contact, waitlist, kitchen, check-in, pre-order conversion, permissions and reporting inside Nohut POS without compromising the existing offline-first financial and synchronization architecture. Production readiness additionally requires verified physical layout, tested concurrency/offline/security/accounting, approved privacy and providers, deployment and in-restaurant verification.

**End of planning specification. No implementation status is claimed.**
