# Licence proxy (VPS)

`https://licence.famaulana.com` → nginx on the VPS (187.77.117.222) → the Worker on `*.workers.dev`.
Some Indonesian ISPs (e.g. XL) block `*.workers.dev`, and `famaulana.com` DNS stays on Hostinger,
so the app never calls workers.dev directly. Creem / Mayar / Lemon Squeezy webhooks still call workers.dev
directly (their servers aren't behind those ISPs), so payments keep working if the VPS is down;
apps keep Pro offline for the licence's 30 days + 14 days grace.

## One-time setup

1. **Hostinger DNS** for famaulana.com: A record `licence` → `187.77.117.222`, and A record
   `licence-staging` → `187.77.117.222`.
2. **Secret** (same value on both sides):
   ```sh
   openssl rand -hex 32                                   # → PROXY_SECRET
   npx wrangler secret put PROXY_SECRET                   # in server/license-worker
   npx wrangler secret put PROXY_SECRET --env staging
   ```
   On the VPS: `/etc/nginx/goble-proxy-secret.conf` (chmod 600) containing
   `set $goble_proxy_secret "<PROXY_SECRET>";`
3. **nginx**: copy `goble-licence.conf` to `/etc/nginx/conf.d/`, `nginx -t && systemctl reload nginx`.
4. **HTTPS**: `certbot --nginx -d licence.famaulana.com -d licence-staging.famaulana.com --redirect`.
5. **Check** from an Indonesian connection: `curl https://licence.famaulana.com/health` → `{"ok":true}`.

If nginx runs in Docker, mount the conf + secret file into the container and run certbot with the
webroot method instead; the `location /` block is the same.
