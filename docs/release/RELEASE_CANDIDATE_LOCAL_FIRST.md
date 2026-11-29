# Nohut POS — local-first release candidate (draft)

Status: candidate for testing. Not "stable" until the owner's physical acceptance below passes.
Version: tag is chosen when cut (no tags exist yet; `v1.0.0-rc1` proposed). `release.yml` builds
Setup.exe, Personel APK and Yönetici APK with SHA256SUMS from one commit.

## Included
- Windows POS: Masalar, orders and additions, Gel-Al, transfers, Nakit/Kart, partial/mixed/split payments, history, receipts.
- Local accounts: individual login for phones and browser apps (username + PIN). Windows POS opens straight to the owner session by owner decision.
- Vardiya/Mesai, weekly payroll ledger, Avans, Hızlı Gider, Gün Sonu Raporu, performance, sales and heatmap.
- Personel and Yönetici Android apps (native Flutter) over the restaurant LAN, including Masalar floor plan, Performansım, Geri Bildirimler / Google İşletme Profili (read-only) and QR Menü Yönetimi.
- Platform Yönetimi with the local Trendyol Aç/Kapat control (reads back before and after, one send, no retry).
- Defender-safe installer: Setup runs no scripts; POS starts the QR publisher itself.
- Public QR menu unchanged.

## Disabled and labeled in this release
Cloud first sync and projections, cloud QR publish, Trendyol cloud proxy, cloud PWAs, FCM push. Cloud paths report "not available" when `cloud-capabilities` is false; nothing is simulated as live.

## Known limitations
- No physical-device verification has been done by Claude. Printing (XP-237B), Defender-on install and both APKs are untested on real hardware.
- Trendyol Aç/Kapat has never been sent live; the first press is the owner's, with the confirmation dialog.
- Android signing keys must exist as repository secrets, else the release build fails.

## Upgrade, backup and rollback
1. Before upgrading, Bulut & Senkronizasyon / Yedekleme: make an encrypted backup and copy it off the PC.
2. Run the new Setup.exe over the existing install. SQLite data, credentials and backups live under the user data folder and are not touched. Old QR PowerShell scripts and shortcuts are removed.
3. Rollback: uninstall, install the previous Setup.exe, restore the encrypted backup if needed. Setup refuses to install over a newer version.

## Owner acceptance steps
Clean install with Defender on; upgrade over current install; print a receipt on XP-237B; take a table order and pay (cash, card, split); both APKs sign in over LAN; iPhone Safari over LAN; restore a backup on a second PC.
