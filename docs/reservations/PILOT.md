# Reservation pilot

This is a test-build slice of the year-round specification. No external hosting, paid channel or production database is connected.

1. Run the existing Windows test build with NOHUT_TEST_BUILD=true on the authoritative test terminal. Open Masalar → Rezervasyonlar.
2. Keep the dialog open. Copy its loopback URL into a browser on that computer. It uses a random local port and the /reservasyon/ route. Closing the dialog destroys the in-memory test database.
3. Use synthetic contact data. Open the same link in a second tab. Try reserving tables 3 and 4 together, then submit the second overlapping request for 4. Only the first may succeed.
4. Try an optional menu item. The catalog comes from the bundled menu snapshot. Channel selection only records a preference. No message is sent. Confirmation via browser is simulated without proof of phone ownership. Alternatively confirm the call in POS. Review the kitchen list, arrival and audit history.
5. Test date and contact filters. No order conversion, receipt or payment takes place.

Demo parameters are 11:00–20:30 start times, half-hour steps, 90-minute service, 30-minute hold, 90-day horizon, Istanbul UTC+3. Pairs 1+2 and 3+4 and capacities are provisional. Geometry uses the Windows layout on opening. Pair animation illustrates default placements only. Never expose this loopback fixture on a LAN or use real personal data.

Run node --test flutter_desktop/tool/reservation_ui.test.mjs from the root. This uses a synthetic DOM and simulated API. Run flutter test test/reservation_book_test.dart in flutter_desktop. A real browser and Windows test still need independent verification.

## Remaining scope

Before rollout implement durable authoritative POS integration, reusable slot policies, configured Ramadan service and actual capacities, approved arrangement geometry, active order checks, protected inbox and projections, permissions, account and guest verification, editing, waitlist, group invites, live menu options, provider-backed messaging, mobile/PWA, physical printing, idempotent conversion, full reports, localization and security tests. Keep existing public QR menu unchanged.
