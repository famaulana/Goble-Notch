# Goble Pro licence server

A Cloudflare Worker (free tier) that checks a licence key with the store that sold it and returns a licence signed with Ed25519. The app verifies the signature offline, so after activation Goble Notch never calls home.

```
App ── POST /activate {key, device} ──▶ Worker ──▶ Lemon Squeezy (cards, PayPal)
                                              └──▶ Mayar (QRIS, e-wallet, VA)
App ◀── {token} (signed licence) ────── Worker
```

- **Lemon Squeezy** keys (UUID format) use the public License API. Seats = the product's activation limit.
- **Mayar** licence codes use the Software License verify API with your API key (kept here as a secret). Seats are tracked in KV.
- Reactivating on the same Mac reuses its seat. "Move to another Mac" in the app calls `/deactivate` to free it.

## One-time setup (≈ 20 minutes)

### 1. Signing keys
```sh
node scripts/pro/make-license-keys.mjs
```
- Paste **PUBLIC** into `ProStore.publicKeyBase64` in `GobleNotch/Core/Pro/ProStore.swift`.
- Keep **PRIVATE** in your password manager. Never commit it.

### 2. Lemon Squeezy (international)
1. Create a store, then a product **Goble Notch Pro** with two variants:
   - **Pro**: $12 (launch discount code for $9), licence keys **on**, activation limit **2**, no expiry.
   - **Supporter**: $29, licence keys **on**, activation limit **5**.
2. Note the **store ID** and the **Supporter variant ID** (wrangler.toml).
3. Copy the checkout link into `ProStore.buyGlobalURL`.

### 3. Mayar (Indonesia, QRIS)
1. Create two **Software License** products: **Goble Notch Pro** Rp 99.000 (launch Rp 79.000) and **Supporter** Rp 299.000.
2. Note each product ID (wrangler.toml) and create an API key (Integration → API Key).
3. Copy the Pro payment link into `ProStore.buyIndonesiaURL`.
4. Test first with the sandbox: set `MAYAR_API_BASE = "https://api.mayar.club"` and a sandbox API key. The Worker accepts Mayar's v1 and v2 reply shapes; check one real reply in `wrangler tail` before launch.

### 4. Deploy
```sh
npm i -g wrangler
cd server/license-worker
wrangler login
wrangler kv namespace create LICENSES        # paste the id into wrangler.toml
wrangler secret put LICENSE_PRIVATE_KEY      # PRIVATE from step 1
wrangler secret put LICENSE_PUBLIC_KEY       # PUBLIC from step 1
wrangler secret put MAYAR_API_KEY
wrangler deploy
```
Put the deployed URL in `ProStore.licenseServer` and rebuild the app.

### 5. Test
```sh
curl -s -X POST https://<your-worker>/activate -H 'Content-Type: application/json' \
  -d '{"key":"<a real test key>","device":"0123456789abcdef0123456789abcdef","deviceName":"Test"}'
```
You should get `{"token":"…"}`. Then activate the same key in a Release build (Debug builds always have Pro on; Settings → Goble Pro → Developer → "Simulate the free version" shows the free app).

## Privacy
The Worker stores only: key → seat id, and seat id → (store, key, hashed device id). No names, no usage data, no IP logs beyond Cloudflare's defaults.
