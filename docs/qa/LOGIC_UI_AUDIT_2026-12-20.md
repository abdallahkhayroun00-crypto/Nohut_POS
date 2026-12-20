# Logic and UI audit, second pass
Base: PR #152 at 5848ef9ac835a1f30aadc749090395901dd4d154 (includes Claude's subsequent SQL test work). Stacked draft PR, no deployment, no database changes, no production requests.

## Source-confirmed issues
| Severity | File | Reproduction and fix |
| --- | --- | --- |
| P1 | flutter_personel/lib/pos_api.dart | Start poll A, then poll B or a write refresh; finish B first and A second. A could replace B's state/revision, or a late failure could mark a successfully refreshed client offline. Guard reads with a generation and refuse callbacks after controller disposal. A write invalidates previous reads. No increase in write retries or changes to stored data. |
| P1 | flutter_personel/lib/reservations_page.dart | One missing/malformed start date threw during build and hid all valid reservations. Skip unparseable dates with an explicit Turkish error count, preserve valid rows, sort actual timestamps rather than strings. A confirmed reservation with null tables now displays the choose-table flow rather than throwing. |
| P2 | flutter_personel/lib/reservations_page.dart | Enter 2026-02-30: regex accepted the impossible date. Validate by ISO round-trip and display inline date error; valid leap day is accepted. Server validation remains authoritative. |

| P1 | flutter_personel/lib/manager_main.dart | Switch dashboard date after comparisons loaded; previous day's comparisons remained visible beside the new day's totals, and a timer refresh during the date picker could prevent loading the chosen day. Reset date-scoped comparisons, guard all overview results by generation, allow replacement on date selection. |

## Added regression coverage
* owner_date_comparisons_audit_test.dart: one date selection/widget test with delayed comparison responses.
* controller_refresh_race_test.dart: three controlled async interleaving/dispose cases.
* reservation_logic_ux_audit_test.dart: one calendar test plus 10 actual Flutter widget cases (5 widths x 2 themes), valid and malformed rows, modal, invalid calendar date, valid leap date.
* tool/logic_ui_audit_preview.dart: separate test-only Flutter web entrypoint using synthetic state, no production credentials.
* pwa/scripts/logic-ui-audit.cjs: 30 Chromium cases (5 widths x 2 themes x 3 real Flutter screens: staff, reservation, owner), captures screenshots, verifies semantics/heading, opens reservation modal and captures it. Blocks all non-loopback network requests. CI workflow uploads evidence even if assertions fail.

## Scope and limits
Production PWA uses Flutter app_main.dart, not the retained TypeScript fixture UI. Browser test compiles the same StaffHome and ReservationsPage widgets but does not sign in to the live app. It does not cover real authorization, payment hardware, store integration, full owner navigation, all forms, offline replay or concurrency against production. No broad new tests claimed as executed until CI reports results. Local environment has Playwright but Chromium executable is missing; Flutter/Dart unavailable. Node syntax check only, YAML parse only. Separate pinned baseline/current reservation evidence workflow reproduces the previous malformed date crash with the same synthetic fixture; screenshots must be verified in CI. Existing #152 pipeline results are not evidence for this new commit. No production data changed.
