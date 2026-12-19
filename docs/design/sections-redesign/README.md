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
