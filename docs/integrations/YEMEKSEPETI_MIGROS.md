# Yemeksepeti and Migros Yemek: what is verified, what is missing

Checked 2026-12-23. Neither integration is operational. Nothing here has been tested against a live provider.

## Yemeksepeti (Delivery Hero)

Two different products, with different hosts and credentials:

| | Restaurant POS Middleware | Partner API |
|---|---|---|
| For | restaurants (this project) | shops and markets (barcodes, SKUs, picking) |
| Host | `integration-middleware.<region>.restaurant-partners.com`; staging is `.stg.` | `yemeksepeti.partner.deliveryhero.io`, sandbox `sandbox.partner.deliveryhero.io` |
| Sign-in | `POST /v2/login`, username + password | `POST /v2/oauth/token`, client id + client secret |
| Token | see provider reference | 2 hours, at most 50 token requests a minute |

Read in the official middleware guides ([Delivery Hero](https://developers.deliveryhero.com/documentation/pos.html), [foodpanda](https://integration.foodpanda.com/en/documentation/), [PedidosYa](https://integrar.pedidosya.com/es/documentation)):

- **One integration per restaurant.** "Vendors can only be under one unique chain and integration." A restaurant that is connected through another integrator cannot be connected here at the same time.
- Credentials are a username, a password and a secret. They are requested from the local Delivery Hero contact, need a signed NDA and a public PGP key, and arrive encrypted. Development uses the staging environment and a test vendor.
- Orders are pushed to an HTTPS endpoint of ours (order dispatch, order status update, menu import request, catalog import result). There is no order polling for processing; the order report covers the last 24 hours only.
- Supported by the provider: accept, reject with a reason, picked up, `POST /v2/orders/{orderToken}/preparation-completed`, item availability, catalog submit, vendor availability (open, closed, closed for a time).
- Middleware source addresses for Middle East + Turkey: 63.32.225.161, 18.202.96.85, 52.208.41.152.
- Not offered in these guides: customer reviews, commission or payout data, order history older than 24 hours.

Not readable without a real browser: the [middleware](https://integration-middleware.stg.restaurant-partners.com/apidocs/pos-middleware-api) and [plugin](https://integration-middleware.stg.restaurant-partners.com/apidocs/pos-plugin-api) references. Still needed from them: request and response bodies, reject reasons, how incoming calls are signed, retry rules, and the production host for Turkey.

## Migros Yemek

- No public official API reference was found. The panel path is Restoran Bilgileri → POS Entegrasyonları: choose the restaurant and the POS company, then Oluştur. It shows the API key, chain ID and restaurant ID (described by [AKINSOFT](https://bilgibankasi.akinsoft.net/tr/home/makale/3691-migros-yemek-entegrasyonu-yardim-dokumani) and [Dinosoft](https://kb.dinosoft.com.tr/tr-TR/cont/dinosoft-migros-yemek-entegrasyonu-72)).
- The existing test calls `GET {base}/Store/GetStoreDetail` with the `XApiKey` header and compares restaurant and chain. It comes from a copy of the provider document and still needs checking against the official one. The base address must come from Migros.
- Still needed from Migros: the API document, the base address, approval of Nohut POS as a POS company, and whether a second POS company can be active beside the first.

## In the Windows settings

- Each provider asks for its own fields. A shop number is refused as a Platform Vendor ID.
- A test reports four steps separately: sign-in, restaurant match, API permissions, live orders. No result says "connected" until a real order proves the last step, and no such test exists yet.
- Records saved by the earlier form are never tested or reused, because their provider was not checked.
- Values are kept with Windows DPAPI and never shown again. They are not sent to the cloud.

## Prepared on our server, not switched on

`20261223140000_nohut_platform_inbox.sql` (not applied to production) stores live orders of both platforms for the phones, so they can arrive while Nohut POS is off. `nohut_platform_inbox_store` takes orders in our own format, with the server key only; `nohut_platform_inbox_view` shows them to people who may see online orders. A provider adapter still has to check the provider's signature and translate its format. The current integrator stays connected (owner, 2026-12-23), so no store is linked.

## Not built

Accept, reject, ready, cancellation, store and product availability, the receiving endpoint or polling for each provider, and printing these orders at Nohut POS. Reports still come from the providers' files. These parts need the missing references above, and server credentials and deployment need the owner's approval.
