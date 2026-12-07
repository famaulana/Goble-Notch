# Goble Pro licensing runbook

Fully automated: buyers get a key by email, activate in the app, move or free their Macs, and
recover lost keys without you touching anything. You only act on Mayar refunds (one admin call).

- Server: `server/license-worker/` (Cloudflare Worker + D1, plain JS). Tests: `npm test` there.
- App: `GobleNotch/Core/Pro/ProStore.swift`, Settings UI in `GobleNotch/Settings/ProPanes.swift`.

## Architecture

```
                 ┌──────────── Lemon Squeezy (cards/PayPal, global) ───────────┐
 buyer ── pays ─▶│ generates the key, limits activations (Pro 2 / Supporter 5), │── receipt + key email
                 │ webhook: order_created, license_key_created, order_refunded  │
                 └───────────────┬──────────────────────────────────────────────┘
                                 │ POST /webhook/lemonsqueezy (X-Signature HMAC)
                                 ▼
 buyer ── pays ─▶ Mayar (QRIS) ─ POST /webhook/mayar?token=… ─▶ ┌─────────────────────────┐
                                                                │ Worker goble-license    │── Resend ─▶ GOBLE-… key email
                                 re-fetch transaction ◀─────────│  D1: licenses,          │            (Mayar buyers,
                                 (MAYAR_API_KEY)                │  activations, orders,   │             /resend, reset codes)
                                                                │  webhook_events,        │
 App (Settings → Goble Pro)                                     │  rate_limits,           │
   /activate {key, device} ────────────────────────────────────▶│  reset_codes            │── LS License API
   ◀── token = Ed25519(payload incl. exp = issued + 30 d)        │                         │   (activate/validate/
   /refresh {token}  (last 7 days, ≤ 1×/day) ──────────────────▶│ re-checks refunds,      │    deactivate)
   /deactivate {token} · /resend {email} · /reset-request · /reset│ revocations, LS status │
                                                                └─────────────────────────┘
```

**Token** = `base64url(payload JSON).base64url(Ed25519 signature)`, payload
`{v:2, plan, email, seats, device, provider, instance, keyHint, issued, exp}`. The app verifies it
offline with `ProStore.publicKeyBase64`; the private key exists only as a Worker secret.

**Life of a licence on a Mac**

| Time since token issued | App state | Network |
|---|---|---|
| 0 – 23 days | Pro | none |
| 23 – 30 days (last week) | Pro | `/refresh` at most once a day (8 s after launch, and on wake) |
| 30 – 44 days, server unreachable | Pro (grace) | keeps trying once a day |
| > 44 days without a successful refresh | Free (token kept) | a later successful refresh turns Pro back on |
| server says `revoked` / `invalid_key` / `not_activated` | Free + notice in Settings | token deleted |

`rate_limited`, `upstream_error`, `server_error`, `invalid_token` and network failures never remove
a licence. The server only says `invalid_key` when Lemon Squeezy explicitly answers "not found";
LS 401/403/429/5xx or an unexpected body become `upstream_error`. A missing or broken
`LICENSE_PRIVATE_KEY` is a 500 `server_error`, and a token whose signature doesn't match the
server's key (key rotated / wrong secret) is `invalid_token`: the app verified that token itself,
so the problem is on the server and the buyer keeps Pro.

### Flow per store

**Lemon Squeezy (global).** LS generates the key and emails it in its receipt. Webhooks record the
key, buyer email and plan in D1 (so `/resend` and "free my Macs" work for LS keys too, and refunds
can find the key). `/activate` calls LS `activate` (LS enforces 2 / 5 activations), stores the
instance in `activations`, and checks our revocations + refunded orders. `/refresh` calls LS
`validate` with the instance. `order_refunded` (full refund) revokes the order's keys; partial
refunds don't. A key that LS reports `disabled` is treated as revoked.

**Mayar (Indonesia, QRIS).** `payment.received` webhook → the Worker re-fetches the transaction
from Mayar's API (never trusts the body) → checks paid + product id → creates one
`GOBLE-XXXX-XXXX-XXXX-XXXX` code per transaction (unique in D1) → emails it via Resend with
`Idempotency-Key: mayar-<transaction id>`. `email_sent_at` is set only after Resend says 2xx; on
failure the webhook answers 500 so Mayar retries, and the retry reuses the same code. Seats (Pro 2,
Supporter 5) are enforced in D1 with one atomic `INSERT … SELECT … WHERE count < seats`.
If the transaction can't be confirmed (Mayar says not found, the reply has no recognisable
status / product id / email, or no transaction id in the webhook), the Worker logs
`MAYAR WEBHOOK NOT PROCESSED (will retry)` and answers 5xx so Mayar retries. It answers 200 only
for a transaction Mayar confirms is not paid or is for another product.
Mayar-native licence codes (Mayar's "Software License" feature) still activate if present, via
Mayar's verify API, with seats counted in D1.

## API

All JSON. Errors: `{ "error": "<code>", "message": "<readable>" }`.

| Endpoint | Body | Success | Errors |
|---|---|---|---|
| `POST /activate` | `{key, device (32 hex), deviceName}` | `{token}` | invalid_key 400, revoked 403, seats_full 409, rate_limited 429, upstream_error 502, bad_request 400 |
| `POST /refresh` | `{token}` (expired tokens accepted) | `{token}` | revoked 403, not_activated 403, invalid_key 400, invalid_token 400, rate_limited 429, upstream_error 502, server_error 500 |
| `POST /deactivate` | `{token}` | `{ok:true}` | invalid_token 400, upstream_error 502, server_error 500 |
| `POST /resend` | `{email}` | `{ok:true, message}` (always the same) | bad_request 400, rate_limited 429 |
| `POST /reset-request` | `{key}` | `{ok:true, message}` (always the same) | rate_limited 429 |
| `POST /reset` | `{key, code}` | `{ok:true, freed:n}` | invalid_code 400, rate_limited 429, upstream_error 502 |
| `GET /health` | | `{ok:true}` | |

Rate limits (per hour; per IP / per key or email): activate 20/10, refresh 60/20, resend 5/3,
reset-request 5/3, reset 10/10. Reset codes expire after 30 minutes and lock after 5 wrong tries.
Rate-limit buckets are stored hashed (no raw IPs or emails).

## One-time setup (owner)

Use Node 22+ for wrangler (`nvm install 22`; tests also run on Node 20).

### 1. Signing keys
```sh
node scripts/pro/make-license-keys.mjs
```
- **PUBLIC** → `ProStore.publicKeyBase64` in `GobleNotch/Core/Pro/ProStore.swift`.
- **PRIVATE** → password manager, then `wrangler secret put LICENSE_PRIVATE_KEY` (step 3). Never commit it.
- `scripts/release.sh` runs `scripts/pro/preflight.sh`, which fails while the placeholder is still there.

### 2. Cloudflare D1
```sh
cd server/license-worker
npm ci
npx wrangler login
npx wrangler d1 create goble-license            # paste database_id into wrangler.toml
npx wrangler d1 migrations apply goble-license --remote
# optional staging:
npx wrangler d1 create goble-license-staging    # paste into [env.staging]
npx wrangler d1 migrations apply goble-license-staging --remote --env staging
```

### 3. Secrets (exact names)
```sh
npx wrangler secret put LICENSE_PRIVATE_KEY     # PRIVATE from step 1
npx wrangler secret put LS_WEBHOOK_SECRET       # the signing secret you type in LS (step 5)
npx wrangler secret put MAYAR_API_KEY           # Mayar → Integration → API Key
npx wrangler secret put MAYAR_WEBHOOK_TOKEN     # random: openssl rand -hex 24
npx wrangler secret put RESEND_API_KEY          # Resend → API Keys (sending access, famaulana.com)
npx wrangler secret put ADMIN_TOKEN             # random: openssl rand -hex 32
npx wrangler secret put MAYAR_CALLBACK_TOKEN    # Mayar → webhook settings → callback/webhook token (sent as X-Callback-Token)
npx wrangler secret put PROXY_SECRET            # random: openssl rand -hex 32, same as the VPS nginx (server/proxy/)
```
Add `--env staging` for staging. For `wrangler dev`, put the same names in
`server/license-worker/.dev.vars` (git-ignored).

### 4. Resend (email)
1. Resend → Domains → add `famaulana.com` (or a subdomain such as `mail.famaulana.com`).
2. Add the DNS records Resend shows: the **SPF** TXT (`v=spf1 include:amazonses.com ~all` on the
   `send` subdomain) and MX, and the **DKIM** TXT (`resend._domainkey`). Wait for "Verified".
3. Add **DMARC** if you don't have one: TXT `_dmarc.famaulana.com` =
   `v=DMARC1; p=none; rua=mailto:<your address>` (tighten to `quarantine` later).
4. Set `EMAIL_FROM` (e.g. `Goble Notch <pro@famaulana.com>`) and `SUPPORT_EMAIL` in `wrangler.toml`.

### 5. Lemon Squeezy
1. Product **Goble Notch Pro**, variants **Pro** and **Supporter**. On each variant enable
   **Generate license keys**, activation limit **2** (Pro) / **5** (Supporter), no expiry.
2. `wrangler.toml`: `LS_STORE_ID`, `LS_PRO_VARIANT_ID`, `LS_SUPPORTER_VARIANT_ID`
   (optional `LS_PRODUCT_ID` to ignore other products' keys).
3. Settings → Webhooks → add `https://<worker>/webhook/lemonsqueezy`, signing secret = the
   `LS_WEBHOOK_SECRET` value, events: **order_created**, **license_key_created**, **order_refunded**.
4. Optional: `LS_WELCOME_EMAIL = "true"` sends our own instructions email too (LS already emails the key).
5. Checkout links → `ProStore.buyGlobalURL` and `website/index.html` (buy buttons).

### 6. Mayar
1. Two products (Pro Rp 99.000, Supporter Rp 299.000). Put their product ids in
   `MAYAR_PRO_PRODUCT_ID` / `MAYAR_SUPPORTER_PRODUCT_ID`.
2. Webhook URL: `https://<worker>/webhook/mayar?token=<MAYAR_WEBHOOK_TOKEN>`. The Worker acts on
   `payment.received` and answers 200 to everything else.
3. Turn **off** Mayar's own licence-code feature on these products (otherwise buyers get two codes;
   both would work, but it's confusing). Leaving it on is harmless.
4. Payment link → `ProStore.buyIndonesiaURL` and `website/index.html`.

### 7. Deploy
```sh
npx wrangler deploy                 # or GitHub Actions → "Licence server" → Run workflow → deploy
curl https://<worker>/health        # {"ok":true}
```
Apps use `https://licence.famaulana.com` (staging: `https://licence-staging.famaulana.com`): nginx on the VPS proxies to the Worker's workers.dev URL, because some Indonesian ISPs (e.g. XL) block `*.workers.dev` and famaulana.com DNS stays on Hostinger. Setup: `server/proxy/README.md` (needs the `PROXY_SECRET` secret). Store webhooks use the workers.dev URLs directly: `https://goble-license.farhanagungmaulana.workers.dev` (staging: `https://goble-license-staging.farhanagungmaulana.workers.dev`). `ProStore.licenseServer` must be the licence.famaulana.com URL.
The Actions deploy job needs a `CLOUDFLARE_API_TOKEN` repo secret (Workers + D1 edit).

## Test mode end-to-end checklist

Run against staging (`wrangler deploy --env staging`) with `npx wrangler tail --env staging` open.

- [ ] `curl <staging>/health` → `{"ok":true}`.
- [ ] **LS test mode**: buy Pro with card `4242 4242 4242 4242`. Tail shows `order_created` and
      `license_key_created` → 200. `GET /admin/license?key=<key>` shows the row with the right plan.
- [ ] Activate the LS key in a Release build pointed at staging; activate a 2nd Mac; 3rd →
      "already active on all its Macs" + **Free my Macs** button.
- [ ] Free my Macs: code arrives by email, all seats freed, this Mac activates.
- [ ] Refund the test order in LS → `order_refunded` → `/admin/license` shows `revoked`; `/refresh`
      with the old token answers `revoked`. (To test the app side quickly, temporarily set the
      Mac's clock forward ~24 days, or use the unit tests.)
- [ ] **Mayar sandbox** (`MAYAR_API_BASE = https://api.mayar.club`, sandbox API key): pay with the
      sandbox QRIS → tail shows `payment.received` → a `GOBLE-…` email arrives.
- [ ] **LAUNCH BLOCKER — confirm Mayar's transaction lookup.** With the sandbox, check that
      `GET {MAYAR_API_BASE}{MAYAR_TRANSACTION_PATH}` returns the paid transaction and that
      `parseMayarTransaction()` (`src/stores.js`) reads its id, status, product id and email. Until
      this works every Mayar webhook answers 5xx (`MAYAR WEBHOOK NOT PROCESSED` in `wrangler tail`)
      and no Mayar buyer gets a key. Do not take real Mayar payments before this passes.
- [ ] Re-send the same Mayar webhook from Mayar's dashboard → no second code, no second email.
- [ ] "Lost your key?" with the buyer email → email with every key; with a random email → same
      message, no email.
- [ ] Move to another Mac → seat freed (`/admin/license` shows one fewer activation).

## Refunds

- **Lemon Squeezy:** refund in LS. The `order_refunded` webhook revokes the key automatically;
  each Mac drops Pro at its next renewal (within ~30 days) with a notice in Settings.
- **Mayar:** Mayar has no refund webhook. Refund in the Mayar dashboard, then:
  ```sh
  curl -X POST https://<worker>/admin/revoke -H "Authorization: Bearer $ADMIN_TOKEN" \
    -H 'Content-Type: application/json' -d '{"key":"GOBLE-XXXX-XXXX-XXXX-XXXX","reason":"mayar refund"}'
  ```
  Find the key by email first if needed (below).

## Reconciling Mayar (weekly, or after any `MAYAR WEBHOOK NOT PROCESSED` log)

Mayar retries failed webhooks for a while, but not forever. Compare Mayar's paid transactions with
what the Worker issued:

```sh
npx wrangler d1 execute goble-license --remote --command \
  "SELECT order_ref, email, plan, status, email_sent_at FROM licenses WHERE order_ref LIKE 'mayar:%' ORDER BY created_at DESC LIMIT 100"
npx wrangler d1 execute goble-license --remote --command \
  "SELECT id, received_at FROM webhook_events WHERE id LIKE 'mayar:%' ORDER BY received_at DESC LIMIT 100"
```

For every paid Pro/Supporter transaction in the Mayar dashboard with no `mayar:<transaction id>`
row, issue the key by hand with `ref` = `mayar:<transaction id>`. That is the same reference the
webhook uses, so running it twice, or a late webhook arriving afterwards, never creates a second key:

```sh
W=https://licence.famaulana.com; A="Authorization: Bearer $ADMIN_TOKEN"; J='Content-Type: application/json'
curl -X POST $W/admin/issue -H "$A" -H "$J" \
  -d '{"email":"buyer@example.com","plan":"pro","ref":"mayar:<transaction id>"}'
```
A row that exists but has `email_sent_at` empty means Resend failed: the next Mayar retry sends it,
or use `/resend` with the buyer's email.

## Admin commands

```sh
W=https://licence.famaulana.com
A="Authorization: Bearer $ADMIN_TOKEN"
J='Content-Type: application/json'

curl "$W/admin/license?email=buyer@example.com" -H "$A"            # all keys for an email
curl "$W/admin/license?key=GOBLE-XXXX-XXXX-XXXX-XXXX" -H "$A"       # one key + its Macs
curl -X POST $W/admin/revoke   -H "$A" -H "$J" -d '{"key":"…","reason":"refund"}'
curl -X POST $W/admin/unrevoke -H "$A" -H "$J" -d '{"key":"…"}'
curl -X POST $W/admin/free     -H "$A" -H "$J" -d '{"key":"…"}'      # free every Mac on a key
curl -X POST $W/admin/issue    -H "$A" -H "$J" \
  -d '{"email":"buyer@example.com","plan":"pro","ref":"mayar-tx-123"}'  # new GOBLE key + email
#   plan: "pro" | "supporter"; "sendEmail": false to only print the key; same "ref" = same key.

npx wrangler d1 execute goble-license --remote \
  --command "SELECT provider, plan, status, COUNT(*) FROM licenses GROUP BY 1,2,3"
```

## Confirmed with the Mayar sandbox (2026-12-07)

- Webhook: `POST` JSON `{event, data:{id, status:"SUCCESS", customerEmail, customerName, productId, productName, amount, …}}`,
  header `X-Callback-Token` (per-merchant token; checked when `MAYAR_CALLBACK_TOKEN` is set).
  `parseMayarTransaction` reads this shape as is. Still to confirm: the transaction lookup API reply.

## Unconfirmed (check before launch)

- **Mayar transaction re-fetch (launch blocker, see the checklist)**: endpoint `MAYAR_TRANSACTION_PATH` (default
  `/hl/v1/transactions/{id}`) and the response shape are assumptions. `parseMayarTransaction()`
  in `src/stores.js` is the only place that reads it and accepts several field names
  (`status` SUCCESS/PAID/settlement, `productId`/`product.id`/`items[0].productId`/`paymentLinkId`,
  `customerEmail`/`customer.email`). The same parser reads the transaction id from the webhook
  body (`data.id` or `data.transactionId`). Confirm with the sandbox.
- **Mayar webhook event name**: assumed `payment.received` in `event` (or `type`).
- **Lemon Squeezy payloads**: assumed `meta.event_name`, `data.id`, `data.attributes.store_id`,
  `first_order_item.variant_id`, `user_email`, `refunded`/`status` on orders, and `key`,
  `order_id`, `activation_limit`, `status`/`disabled` on license keys. LS License API replies are
  assumed to carry `meta.store_id/order_id/variant_id/customer_email` and `license_key.status`.
- **Public key derivation** in the Worker (`exportKey("jwk")` on the Ed25519 private key) works in
  Node; if workerd ever refuses it, set the optional `LICENSE_PUBLIC_KEY` secret.

## Privacy

D1 stores: licence keys with the buyer email and plan, hashed device ids with the Mac's name, LS
instance ids, webhook event ids, hashed rate-limit buckets, and hashed one-time reset codes. No
usage data. The app only calls the server to activate, free a seat, recover a key, and renew in the
last week of each 30-day licence.
