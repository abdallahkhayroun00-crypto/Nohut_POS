# Customer reservation page v2

Full redesign (owner 2026-12-18) of `nohutfalafel.github.io/reservasyon/`, in the QR menu identity
(Bree Serif, Barlow Semi Condensed, Caveat; deep green, cream, gold). Static files, no build step.

- Talks to the existing edge function `reservation-inbox` (`availability`, `create`, `status`,
  `lookup`, `editAvailability`, `edit`, `cancel`). No new backend, no paid messaging.
- Customers can change or cancel with reservation no + phone; staff accept the proposal.
- Browser notifications while the page is open (free); `.ics` calendar file.
- `menu.js` is generated from `qr-menu/menu-data.js`; names must match the edge function allow-list.

Deploy: copy this folder over the `reservasyon` GitHub Pages repo (Claude has no access to it).
Smoke test (fake backend): `node web/reservasyon/test/smoke.cjs [screenshotDir]`.
