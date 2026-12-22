# POS sections: logic first, then design

The owner asked on 2026-12-19 for each section's logic to be read before its design changes. Each entry lists the logic found and what changed.

## 1. Platform Yönetimi

**Logic found**
- One `PlatformControl` feeds both the page and the Ana Sayfa quick widget.
- `load()` never calls a provider. The page verifies on open and then every minute with `refresh` (`GET .../stores`).
- Aç/Kapat works like this:
  - the operator confirms first;
  - the live status is read back and must still equal what the operator saw;
  - exactly one restaurant must be returned;
  - one `PUT .../status` is sent;
  - the result is shown only after a read-back, and nothing is retried.
- The Trendyol client (`TgoMealAdmin`) could already write working hours, product status and section status, but no screen used them.
- The İşlem Geçmişi lived in memory only, so it was lost on every restart.
- Yemeksepeti and Migros have no integration and showed three equal empty cards.

**What changed**
- **Store data**
  - The store read now also keeps the platform's `workingHours`.
  - A new read-only menu read, `GET .../stores/{id}/products`, is parsed tolerantly into `PlatformCatalog`. Anything unrecognised shows "okunamadı" and allows no switches.
- **New commands**, each built the same way as Aç/Kapat (confirm, live-state check, a single write, read-back, history entry):
  - product on/off;
  - category on/off;
  - weekly hours.
- **History** is kept in `platform-audit.json` next to the POS database (last 50 entries).
- **Page layout**
  - Trendyol GO hero: status, Restoranı Aç/Kapat, Yenile, and today's hours, products on sale, open categories and last action.
  - Menu panel: search, Tümü/Satışta/Kapalı filter, collapsible categories with a switch per category and per product.
  - Hours panel: the week with today highlighted and a Düzenle dialog (one interval per day, a day switched off is closed).
  - History timeline.
  - Yemeksepeti and Migros moved to a compact "Diğer platformlar" row.
- **Phones**
  - LAN phones get the same commands through `ownerPlatform`: `menu`, `product`, `section`, `hours`. All need confirmation and the toggle grant.
  - The cloud app shows the same layout. It stays read-only because cloud Aç/Kapat, catalog and hours writes need a new remote-command type and a production migration. Hours are edited on Nohut POS.

## 2. QR Menü Yönetimi

**Logic found** (unchanged)
- Edits go into a local draft.
- The header shows the publish state, the facts, Önizle, the primary action (Gözden Geçir ve Yayınla / Yenile) and the more menu.
- On each row: a price quick edit, Stokta/Tükendi, QR visibility, and a more menu (Düzenle, Fiyat, Görsel, Geri Al).
- There are tabs for categories and campaigns. Publishing goes through review, confirm and verify.

**What changed (display only)**
- Status card: a coloured left accent by state and a larger state title. The facts sit in one quiet strip instead of grey boxes.
- Product list:
  - grouped under category headers, with "Kategori QR’de gizli" shown when the category is hidden;
  - the repeated KATEGORİ column is gone and rows are denser;
  - quick filters with counts: Tümü, Stokta, Tükendi, QR’de gizli, Taslakta.
- The cloud app's Menü Yönetimi gets the same treatment: accent, category groups, and Stokta/Tükendi/Gizli filters.

## 3. Açık Hesaplar

**Logic found**
- `pickupOpenAccounts` groups unpaid or partly paid Gel-Al orders. The key is a customer id, a phone number, or the single order.
- Balances come only from payment records.
- Actions per account:
  - Hesap Fişi / Tümünün Fişi (one non-fiscal slip);
  - Tüm Siparişleri Birlikte Öde (only for id/phone accounts with more than one order).
- Actions per order: Sipariş Detayı, Tarihi Düzenle (needs a reason; payments are unchanged), Ödeme Al, Müşteriye Bağla.

**What changed (display only, same callbacks)**
- Summary tiles: Kalan Toplam, ödenmemiş sipariş, kısmi ödenen, en eski hesap.
- Search with sorting: en yüksek tutar or en eski.
- Each account card shows initials, a "Kısmi ödeme" badge, phone · orders · oldest date, and KALAN on the right. The account actions sit in a bar.
- Each order row shows Toplam / Ödenen / Kalan columns and compact actions.
- The empty state explains when accounts appear.

## 4. Rezervasyonlar

**Logic found:** a day view (`reservationsForDay`, Istanbul business day), four counters, a list with a detail pane. Status changes go through `ReservationStateMachine`.

**What changed**
- An empty day no longer shows a blank box. It explains how bookings arrive, offers Yeni Rezervasyon, and lists up to six coming days with bookings in the next 30 days. One tap jumps to that day.

## 5. Masalar & Siparişler

**Logic found:** a table that is paid but still open (`orderDueCents == 0`, not closed) stays on the plan and in Açık Masalar until it is released.

**What changed:** such tables showed "0,00 ₺". The plan tile and the open-order card now show the paid amount, and the status still says Ödendi.

## 6. Finans & Raporlar (one section, 2026-12-22)

- Logic: sales, minus the month's costs, leaves what is kept. The page opens with that line and a bar of where the money went; nothing is recalculated for the page.
- Tabs: Özet, Satış Raporu, Günlük Malzeme, Sabit Giderler, Diğer Giderler. A line in Özet opens its own list; wages open Personel › Maaşlar.
- "Kalan" stays out of the bar while a commission rate is missing.

## 7. Personel (new section, 2026-12-22)

- Everything about a person is here, not in Ayarlar or Finans: photo, Mesai, Vardiya, Maaş, details, account and phone access.
- The week arrows reach old weeks. Their hours, plans and payments can be corrected; a correction asks for a reason and is audited.
- Changes use the same rules as the phones (workforce.dart) and are tried on a copy first, so an error shows in the form.
- Details (phone, IBAN, birthday, photo link) are saved in the cloud with the value that was read. If the person changed them meanwhile, nothing is overwritten.

## Checked, no change needed now
Genel Bakış, Online Siparişler, Finans, Raporlar, Geri Bildirimler, Google İşletme Profili, Market Fiyat Takibi, Ayarlar. Finans, Raporlar, Geri Bildirimler and Google were redesigned and accepted in PR #138. Rendered with data by `test/visual/all_sections_data_render_test.dart`.

## 8. Ayarlar, bell and sync alert (owner 2026-12-22)

- Pages: Durum, Yazıcı & Fiş, Bildirimler & Sesler, Entegrasyonlar, Güvenlik (only with a PIN), Bulut & Senkronizasyon,
  Yedekleme. Staff left for the Personel section. Durum lists what needs attention; a row opens the page that fixes it.
- Removed: quick tiles, advice texts, the Migros checklist, a second test print, notification history (now behind the bell).
- Added: review sound, payroll reminder times and payday, the platform cut (read here, changed in Satış Raporu).
- `sync_alert.dart` shows a notice on Genel Bakış only when sync stopped or the network has been away for 5 minutes.
- Phones: Ayarlar holds only what the phone can change. Genel Bakış says so when Nohut POS sent nothing for an hour.

## 9. Order options (owner 2026-12-22)

- `Yarım porsiyon` (half price) and `İndirim %n` on one product are the first parts of the line's note
  (`PriceNote` in `nohut_core/dish_options.dart`), so the kitchen reads them and the POS derives the price from the note.
- A campaign has one section per product (removals, heat, note, discount) plus "Tüm menü"; two menus may differ.
- İndirim asks "Tüm hesap" or "Yalnız ürün". The price rules of the whole-bill discount apply to both.
- `ordering_menu` also carries dish descriptions; a taken order shows its campaign parts (migration `20261222120000`).
