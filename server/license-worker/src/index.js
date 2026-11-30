// Goble Notch licence server: a Cloudflare Worker (free tier is plenty).
//
// POST /activate   { key, device, deviceName }  →  { token } | { error }
// POST /deactivate { token }                     →  { ok: true } | { error }
//
// The app sends a licence key once. This Worker checks it with the store that sold it
// (Lemon Squeezy for cards/PayPal, Mayar for QRIS), then returns a small licence signed
// with Ed25519. The app verifies that signature offline with the public key and never
// calls home again. The Mayar API key and the signing key stay here, never in the app.
//
// Secrets (wrangler secret put …): LICENSE_PRIVATE_KEY, LICENSE_PUBLIC_KEY, MAYAR_API_KEY
// Vars (wrangler.toml): LS_STORE_ID, LS_SUPPORTER_VARIANT_ID, MAYAR_PRO_PRODUCT_ID,
//                       MAYAR_SUPPORTER_PRODUCT_ID, MAYAR_API_BASE
// KV namespace binding: LICENSES (seat bookkeeping)

const SEATS = { pro: 2, supporter: 5 };

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") return new Response(null, { status: 204 });
    if (request.method !== "POST") return json({ error: "Not found" }, 404);
    let body;
    try {
      body = await request.json();
    } catch {
      return json({ error: "Bad request" }, 400);
    }
    const path = new URL(request.url).pathname;
    try {
      if (path === "/activate") return await activate(body, env);
      if (path === "/deactivate") return await deactivate(body, env);
    } catch (e) {
      console.error(e);
      return json({ error: "The licence server had a problem. Please try again in a minute." }, 500);
    }
    return json({ error: "Not found" }, 404);
  },
};

// MARK: Activate

async function activate({ key, device, deviceName }, env) {
  key = String(key || "").trim();
  if (!key) return json({ error: "Paste your licence key first." }, 400);
  if (!/^[0-9a-f]{32}$/.test(String(device || ""))) return json({ error: "Please update Goble Notch." }, 400);
  const name = String(deviceName || "Mac").slice(0, 60);

  // Lemon Squeezy keys look like UUIDs; anything else is treated as a Mayar licence code.
  const isLemon = /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/i.test(key);
  const result = isLemon ? await lemonActivate(key, device, name, env) : await mayarActivate(key, device, env);
  if (result.error) return json({ error: result.error }, 400);

  const payload = {
    plan: result.plan,
    email: result.email || "",
    seats: SEATS[result.plan],
    device,
    provider: result.provider,
    instance: result.instance,
    keyHint: key.slice(-4),
    issued: Math.floor(Date.now() / 1000),
  };
  return json({ token: await sign(payload, env) });
}

async function lemonActivate(key, device, name, env) {
  // Same Mac activating again (reinstall): reuse its seat instead of taking a new one.
  const remembered = await env.LICENSES.get(`ls:${key}:${device}`);
  if (remembered) {
    const v = await lemon("validate", { license_key: key, instance_id: remembered });
    if (v.valid && sameStore(v, env)) return lemonResult(v, remembered, env);
  }
  const r = await lemon("activate", { license_key: key, instance_name: `${name} (${device.slice(0, 6)})` });
  if (!r.activated) {
    const msg = String(r.error || "");
    if (/limit/i.test(msg)) {
      return { error: "This key is already active on all its Macs. On the other Mac, open Settings → Goble Pro → Move to another Mac." };
    }
    return { error: "This licence key isn't valid. Check your receipt email, or contact support." };
  }
  if (!sameStore(r, env)) return { error: "This key belongs to a different product." };
  const instance = r.instance?.id || "";
  await env.LICENSES.put(`ls:${key}:${device}`, instance);
  await env.LICENSES.put(`inst:${instance}`, JSON.stringify({ provider: "lemonsqueezy", key, device }));
  return lemonResult(r, instance, env);
}

function lemonResult(r, instance, env) {
  const supporter = String(r.meta?.variant_id) === String(env.LS_SUPPORTER_VARIANT_ID);
  return { plan: supporter ? "supporter" : "pro", email: r.meta?.customer_email, provider: "lemonsqueezy", instance };
}

function sameStore(r, env) {
  return !env.LS_STORE_ID || String(r.meta?.store_id) === String(env.LS_STORE_ID);
}

// Lemon Squeezy License API: public endpoints, no API key needed.
async function lemon(action, fields) {
  const res = await fetch(`https://api.lemonsqueezy.com/v1/licenses/${action}`, {
    method: "POST",
    headers: { Accept: "application/json", "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(fields),
  });
  return res.json();
}

// Mayar "Software License" products. Seats are tracked here in KV.
async function mayarActivate(code, device, env) {
  const products = [
    ["pro", env.MAYAR_PRO_PRODUCT_ID],
    ["supporter", env.MAYAR_SUPPORTER_PRODUCT_ID],
  ].filter(([, id]) => id);
  for (const [plan, productId] of products) {
    const info = await mayarVerify(code, productId, env);
    if (!info.valid) continue;
    const seatsKey = `mayar:${code}`;
    const seats = JSON.parse((await env.LICENSES.get(seatsKey)) || "[]");
    if (!seats.includes(device)) {
      if (seats.length >= SEATS[plan]) {
        return { error: "Kode lisensi ini sudah aktif di semua Mac-nya. Di Mac lain, buka Settings → Goble Pro → Move to another Mac." };
      }
      seats.push(device);
      await env.LICENSES.put(seatsKey, JSON.stringify(seats));
    }
    const instance = `mayar-${code.slice(-6)}-${device.slice(0, 8)}`;
    await env.LICENSES.put(`inst:${instance}`, JSON.stringify({ provider: "mayar", key: code, device }));
    return { plan, email: info.email, provider: "mayar", instance };
  }
  return { error: "Kode lisensi tidak valid. Cek email struk Mayar kamu. (This licence code isn't valid.)" };
}

async function mayarVerify(licenseCode, productId, env) {
  const base = env.MAYAR_API_BASE || "https://api.mayar.id";
  const res = await fetch(`${base}/software/v2/license/verify`, {
    method: "POST",
    headers: { Authorization: `Bearer ${env.MAYAR_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({ licenseCode, productId }),
  });
  if (!res.ok) return { valid: false };
  const j = await res.json();
  // Mayar's reply nests the licence under data (v2) or at the top (v1); accept either.
  const lic = j?.data?.licenseCode ?? j?.licenseCode ?? j?.data ?? {};
  const record = Array.isArray(lic) ? lic[0] : lic;
  const status = String(record?.status || "").toUpperCase();
  const expires = record?.expiredAt ? Date.parse(record.expiredAt) : NaN;
  const valid = status === "ACTIVE" && (isNaN(expires) || expires > Date.now());
  const email = record?.customer?.email ?? j?.data?.customer?.email ?? "";
  return { valid, email };
}

// MARK: Deactivate (free a seat)

async function deactivate({ token }, env) {
  const payload = await verify(String(token || ""), env);
  if (!payload) return json({ error: "Invalid licence." }, 400);
  const stored = JSON.parse((await env.LICENSES.get(`inst:${payload.instance}`)) || "null");
  if (stored?.provider === "lemonsqueezy") {
    await lemon("deactivate", { license_key: stored.key, instance_id: payload.instance });
    await env.LICENSES.delete(`ls:${stored.key}:${payload.device}`);
  } else if (stored?.provider === "mayar") {
    const seatsKey = `mayar:${stored.key}`;
    const seats = JSON.parse((await env.LICENSES.get(seatsKey)) || "[]").filter((d) => d !== payload.device);
    await env.LICENSES.put(seatsKey, JSON.stringify(seats));
  }
  await env.LICENSES.delete(`inst:${payload.instance}`);
  return json({ ok: true });
}

// MARK: Ed25519 tokens: base64url(payload JSON) "." base64url(signature)

async function sign(payload, env) {
  const bytes = new TextEncoder().encode(JSON.stringify(payload));
  const key = await crypto.subtle.importKey("pkcs8", b64decode(env.LICENSE_PRIVATE_KEY), { name: "Ed25519" }, false, ["sign"]);
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, key, bytes));
  return `${b64url(bytes)}.${b64url(sig)}`;
}

async function verify(token, env) {
  const [p, s] = token.split(".");
  if (!p || !s) return null;
  const bytes = b64urlDecode(p);
  const key = await crypto.subtle.importKey("raw", b64decode(env.LICENSE_PUBLIC_KEY), { name: "Ed25519" }, false, ["verify"]);
  const ok = await crypto.subtle.verify({ name: "Ed25519" }, key, b64urlDecode(s), bytes);
  return ok ? JSON.parse(new TextDecoder().decode(bytes)) : null;
}

function b64decode(s) {
  return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
}

function b64url(bytes) {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function b64urlDecode(s) {
  s = s.replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  return b64decode(s);
}

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), { status, headers: { "Content-Type": "application/json" } });
}
