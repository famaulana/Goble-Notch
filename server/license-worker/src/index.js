// Goble Notch licence server: a Cloudflare Worker + D1. Runbook: docs/LICENSING.md
//
// App endpoints (JSON in, JSON out; errors are { error: <code>, message } with an HTTP status):
//   POST /activate       { key, device, deviceName }  → { token }
//   POST /refresh        { token }                    → { token }        (re-checks refunds/revocations)
//   POST /deactivate     { token }                    → { ok }           (frees this Mac's seat)
//   POST /resend         { email }                    → { ok }           (always the same reply)
//   POST /reset-request  { key }                      → { ok }           (always the same reply)
//   POST /reset          { key, code }                → { ok, freed }    (frees every Mac on the key)
//   GET  /health                                      → { ok }
// Store webhooks:
//   POST /webhook/lemonsqueezy   (X-Signature: hex HMAC-SHA256 of the raw body)
//   POST /webhook/mayar?token=…  (MAYAR_WEBHOOK_TOKEN)
//   POST /webhook/creem          (creem-signature: hex HMAC-SHA256 of the raw body, CREEM_WEBHOOK_SECRET)
// Admin (Authorization: Bearer ADMIN_TOKEN):
//   GET  /admin/license?key=… | ?email=…
//   POST /admin/revoke {key, reason} · /admin/unrevoke {key} · /admin/free {key}
//   POST /admin/issue {email, plan, sendEmail?, ref?}
//
// Error codes: bad_request, invalid_key, invalid_token, invalid_code, revoked, not_activated, seats_full,
//              rate_limited, unauthorized, not_found, upstream_error, server_error.

import * as db from "./db.js";
import { licenseEmail, resendEmail, resetEmail, sendEmail, welcomeEmail } from "./email.js";
import {
  UpstreamError,
  creemPlan,
  debugLog,
  lemon,
  lemonKeyDisabled,
  lemonNotFound,
  lemonPlan,
  lemonPlanFromReply,
  lemonSameStore,
  mayarFetchTransaction,
  mayarPlan,
  mayarVerifyNativeCode,
  parseMayarTransaction,
} from "./stores.js";
import { buildPayload, signToken, verifyToken } from "./token.js";
import {
  HttpError,
  SEATS,
  clientIP,
  fail,
  generateCode,
  hex,
  hmacSha256Hex,
  isEmail,
  json,
  keyKind,
  normalizeKey,
  nowSeconds,
  randomChars,
  safeEqual,
  sha256Hex,
} from "./util.js";

const HOUR = 3600;
const RESET_CODE_MINUTES = 30;
const RESET_MAX_ATTEMPTS = 5;

/** Per-hour limits: [per IP, per key/email]. */
const LIMITS = {
  activate: [20, 10],
  refresh: [60, 20],
  resend: [5, 3],
  "reset-request": [5, 3],
  reset: [10, 10],
};

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";
    try {
      if (request.method === "GET" && path === "/health") return json({ ok: true });
      if (path.startsWith("/admin/")) return await admin(request, env, url, path);
      if (request.method !== "POST") return fail("not_found");
      if (path === "/webhook/lemonsqueezy") return await lemonWebhook(request, env);
      if (path === "/webhook/mayar") return await mayarWebhook(request, env, url);
      if (path === "/webhook/creem") return await creemWebhook(request, env);

      const handler = ROUTES[path];
      if (!handler) return fail("not_found");
      let body;
      try {
        body = await request.json();
      } catch {
        return fail("bad_request");
      }
      if (!body || typeof body !== "object") return fail("bad_request");
      return await handler(body, env, request, ctx);
    } catch (e) {
      if (e instanceof HttpError) return fail(e.code, e.publicMessage);
      if (e instanceof UpstreamError) {
        console.error(e.message);
        return fail("upstream_error");
      }
      console.error(e?.stack || e);
      return fail("server_error");
    }
  },
};

const ROUTES = {
  "/activate": activate,
  "/refresh": refresh,
  "/deactivate": deactivate,
  "/resend": resend,
  "/reset-request": resetRequest,
  "/reset": reset,
};

async function rateLimit(env, request, ctx, name, subject) {
  const now = nowSeconds(env);
  const [perIP, perSubject] = LIMITS[name];
  const ipOK = await db.hit(env, `${name}:ip:${await clientIP(request, env)}`, perIP, HOUR, now);
  const subjectOK = subject ? await db.hit(env, `${name}:s:${String(subject).toLowerCase()}`, perSubject, HOUR, now) : true;
  if (Math.random() < 0.02) ctx?.waitUntil?.(db.pruneRateLimits(env, now).catch(() => {}));
  if (!ipOK || !subjectOK) throw new HttpError("rate_limited");
}

const background = (ctx, promise) => {
  const p = promise.catch((e) => console.error(e?.stack || e));
  if (ctx?.waitUntil) ctx.waitUntil(p);
  return p;
};

// MARK: /activate

async function activate(body, env, request, ctx) {
  const raw = String(body.key || "").trim();
  if (!raw) throw new HttpError("invalid_key", "Paste your licence key first.");
  const device = String(body.device || "");
  if (!/^[0-9a-f]{32}$/.test(device)) throw new HttpError("bad_request", "Please update Goble Notch.");
  const deviceName = String(body.deviceName || "Mac").slice(0, 60);
  const key = normalizeKey(raw);
  await rateLimit(env, request, ctx, "activate", key);

  const now = nowSeconds(env);
  const looksGoble = /^GOBLE/i.test(raw.replace(/[\s-]/g, ""));
  const kind = looksGoble ? "goble" : keyKind(key);
  const seat =
    kind === "lemonsqueezy"
      ? await activateLemon(env, key, device, deviceName, now)
      : kind === "goble"
        ? await activateOwnCode(env, key, device, deviceName, now)
        : await activateMayarNative(env, key, device, deviceName, now);
  return json({ token: await signToken(buildPayload({ ...seat, device, key }, now), env) });
}

const newInstance = (prefix) => `${prefix}_${randomChars(16).toLowerCase()}`;

async function activateOwnCode(env, key, device, deviceName, now) {
  const lic = await db.getLicense(env, key);
  if (!lic || lic.provider !== "goble") throw new HttpError("invalid_key");
  if (lic.status === "revoked") throw new HttpError("revoked");
  const row = await db.claimSeat(env, { key, device, deviceName, instance: newInstance("gb"), seats: lic.seats }, now);
  if (!row) throw new HttpError("seats_full");
  return { plan: lic.plan, email: lic.email, seats: lic.seats, provider: "goble", instance: row.instance };
}

async function activateMayarNative(env, key, device, deviceName, now) {
  let lic = await db.getLicense(env, key);
  if (lic && lic.provider !== "mayar") throw new HttpError("invalid_key");
  if (lic?.status === "revoked") throw new HttpError("revoked");
  const info = await mayarVerifyNativeCode(key, env);
  if (!info) throw new HttpError("invalid_key");
  await db.upsertLicense(env, { key, provider: "mayar", plan: info.plan, seats: SEATS[info.plan], email: info.email }, now);
  lic = await db.getLicense(env, key);
  const row = await db.claimSeat(env, { key, device, deviceName, instance: newInstance("my"), seats: lic.seats }, now);
  if (!row) throw new HttpError("seats_full");
  return { plan: lic.plan, email: lic.email, seats: lic.seats, provider: "mayar", instance: row.instance };
}

const lsOrderId = (id) => `lemonsqueezy:${id}`;

async function lemonRevoked(env, key, orderId) {
  const lic = await db.getLicense(env, key);
  if (lic?.status === "revoked") return true;
  if (orderId != null && orderId !== "") {
    const order = await db.getOrder(env, lsOrderId(orderId));
    if (order?.status === "refunded") return true;
  }
  return false;
}

/** Saves what LS told us about a key (plan, email, order) and returns the seat for the token. */
async function rememberLemon(env, key, reply, instance, now) {
  const plan = lemonPlanFromReply(reply, env);
  const email = reply?.meta?.customer_email || "";
  const orderRef = reply?.meta?.order_id != null ? String(reply.meta.order_id) : null;
  await db.upsertLicense(env, { key, provider: "lemonsqueezy", plan, seats: SEATS[plan], email, orderRef }, now);
  return { plan, email, seats: SEATS[plan], provider: "lemonsqueezy", instance };
}

async function activateLemon(env, key, device, deviceName, now) {
  if ((await db.getLicense(env, key))?.status === "revoked") throw new HttpError("revoked");

  // Same Mac again (reinstall): reuse its LS instance instead of taking a new activation.
  const known = await db.activation(env, key, device);
  if (known) {
    const v = await lemon("validate", { license_key: key, instance_id: known.instance });
    if (v.valid && lemonSameStore(v, env)) {
      if (await lemonRevoked(env, key, v.meta?.order_id)) throw new HttpError("revoked");
      await db.touch(env, key, device, deviceName, now);
      return rememberLemon(env, key, v, known.instance, now);
    }
    if (lemonKeyDisabled(v)) throw new HttpError("revoked");
    if (!lemonNotFound(v)) throw new UpstreamError(`lemonsqueezy validate: ${v.error}`);
    await db.deleteActivation(env, key, device); // instance is gone on LS's side; take a fresh one
  }

  const r = await lemon("activate", { license_key: key, instance_name: `${deviceName} (${device.slice(0, 6)})` });
  if (!r.activated) {
    if (lemonKeyDisabled(r)) throw new HttpError("revoked");
    if (/limit/i.test(String(r.error || ""))) throw new HttpError("seats_full");
    if (lemonNotFound(r)) throw new HttpError("invalid_key");
    throw new UpstreamError(`lemonsqueezy activate: ${r.error}`);
  }
  let instance = r.instance?.id || "";
  if (!lemonSameStore(r, env) || !instance) {
    if (instance) await lemon("deactivate", { license_key: key, instance_id: instance }).catch(() => {});
    throw new HttpError("invalid_key", "This key belongs to a different product.");
  }
  if (await lemonRevoked(env, key, r.meta?.order_id)) {
    await lemon("deactivate", { license_key: key, instance_id: instance }).catch(() => {});
    throw new HttpError("revoked");
  }
  const mine = instance;
  const releaseMine = () =>
    lemon("deactivate", { license_key: key, instance_id: mine }).catch((e) => console.error(`orphaned LS instance ${mine}: ${e.message}`));
  let row;
  try {
    row = await db.putLemonActivation(env, { key, device, deviceName, instance }, now);
  } catch (e) {
    await releaseMine(); // couldn't record it: give the LS activation back
    throw e;
  }
  if (row && row.instance !== mine) {
    // The same Mac activated twice at once and the other request won: keep its instance, free ours.
    await releaseMine();
    instance = row.instance;
  }
  return rememberLemon(env, key, r, instance, now);
}

// MARK: /refresh — a new 30-day token if the key is still good

async function refresh(body, env, request, ctx) {
  const p = await verifyToken(body.token, env); // throws (→ 500) if the signing key is missing/broken
  if (!p) {
    console.error("refresh: token signature doesn't match LICENSE_PRIVATE_KEY (key rotated or wrong secret?)");
    throw new HttpError("invalid_token");
  }
  if (!p.instance || !p.device) throw new HttpError("invalid_token");
  const act = await db.activationByInstance(env, String(p.instance), String(p.device));
  if (!act) throw new HttpError("not_activated");
  await rateLimit(env, request, ctx, "refresh", act.key);
  const now = nowSeconds(env);
  const lic = await db.getLicense(env, act.key);
  if (lic?.status === "revoked") throw new HttpError("revoked");

  let seat;
  if (keyKind(act.key) === "lemonsqueezy") {
    const v = await lemon("validate", { license_key: act.key, instance_id: act.instance });
    if (!v.valid) {
      if (lemonKeyDisabled(v)) throw new HttpError("revoked");
      // Only an explicit "not found" from LS may take a licence away; anything else is "try later".
      if (!lemonNotFound(v)) throw new UpstreamError(`lemonsqueezy validate: ${v.error}`);
      if (v.license_key || /instance/i.test(String(v.error || ""))) {
        // Key exists but this instance doesn't (freed in LS's dashboard).
        await db.deleteActivation(env, act.key, act.device);
        throw new HttpError("not_activated");
      }
      throw new HttpError("invalid_key");
    }
    if (await lemonRevoked(env, act.key, v.meta?.order_id)) throw new HttpError("revoked");
    seat = await rememberLemon(env, act.key, v, act.instance, now);
  } else {
    if (!lic) throw new HttpError("invalid_key");
    seat = { plan: lic.plan, email: lic.email, seats: lic.seats, provider: lic.provider, instance: act.instance };
  }
  await db.touch(env, act.key, act.device, null, now);
  return json({ token: await signToken(buildPayload({ ...seat, device: act.device, key: act.key }, now), env) });
}

// MARK: /deactivate — free this Mac's seat

async function deactivate(body, env) {
  const p = await verifyToken(body.token, env); // throws (→ 500) if the signing key is missing/broken
  if (!p) throw new HttpError("invalid_token");
  const act = await db.activationByInstance(env, String(p.instance || ""), String(p.device || ""));
  if (act) await freeActivation(env, act);
  return json({ ok: true });
}

/** Frees one seat (and the LS instance). Throws UpstreamError if LS can't be reached. */
async function freeActivation(env, act) {
  if (keyKind(act.key) === "lemonsqueezy") {
    const r = await lemon("deactivate", { license_key: act.key, instance_id: act.instance });
    // Already gone on LS's side counts as freed.
    if (!r.deactivated && !lemonNotFound(r)) {
      throw new UpstreamError(`lemonsqueezy deactivate refused: ${r.error}`);
    }
  }
  await db.deleteActivation(env, act.key, act.device);
}

async function freeAll(env, key) {
  const acts = await db.activationsFor(env, key);
  let freed = 0;
  let failed = 0;
  for (const a of acts) {
    try {
      await freeActivation(env, { ...a, key });
      freed++;
    } catch (e) {
      console.error(e.message);
      failed++;
    }
  }
  if (failed) throw new UpstreamError(`freed ${freed}, ${failed} failed`);
  return freed;
}

// MARK: /resend — email every key bought with this address (same reply whether or not it exists)

async function resend(body, env, request, ctx) {
  const email = String(body.email || "").trim().toLowerCase();
  if (!isEmail(email)) throw new HttpError("bad_request", "Enter the email address you used to buy.");
  await rateLimit(env, request, ctx, "resend", email);
  // Look-up and sending happen after the reply, so timing doesn't reveal whether the address bought.
  background(
    ctx,
    (async () => {
      const list = await db.licensesByEmail(env, email);
      if (list.length) await sendEmail(env, { to: email, ...resendEmail(env, list) });
    })(),
  );
  return json({ ok: true, message: "If that address bought Goble Pro, its key is on its way. Check your inbox (and spam)." });
}

// MARK: /reset-request + /reset — "free my Macs" without contacting support

const normalizeResetCode = (s) => String(s || "").toUpperCase().replace(/[\s-]/g, "").replace(/O/g, "0").replace(/[IL]/g, "1");

async function resetRequest(body, env, request, ctx) {
  const key = normalizeKey(body.key);
  if (!key) throw new HttpError("invalid_key", "Paste your licence key first.");
  await rateLimit(env, request, ctx, "reset-request", key);
  background(
    ctx,
    (async () => {
      const now = nowSeconds(env);
      let lic = await db.getLicense(env, key);
      if (!lic && keyKind(key) === "lemonsqueezy") {
        // LS key we haven't seen in a webhook yet: ask LS who bought it.
        const v = await lemon("validate", { license_key: key });
        if (v.valid && lemonSameStore(v, env)) {
          await rememberLemon(env, key, v, "", now);
          lic = await db.getLicense(env, key);
        }
      }
      if (!lic || lic.status !== "active" || !isEmail(lic.email)) return;
      const raw = randomChars(8);
      const code = `${raw.slice(0, 4)}-${raw.slice(4)}`;
      await db.putResetCode(env, key, await sha256Hex(`${key}:${raw}`), now + RESET_CODE_MINUTES * 60);
      await sendEmail(env, { to: lic.email, ...resetEmail(env, { key, code, minutes: RESET_CODE_MINUTES }) });
    })(),
  );
  return json({ ok: true, message: "If that key exists, we emailed a reset code to the address that bought it." });
}

async function reset(body, env, request, ctx) {
  const key = normalizeKey(body.key);
  if (!key) throw new HttpError("invalid_key", "Paste your licence key first.");
  await rateLimit(env, request, ctx, "reset", key);
  const now = nowSeconds(env);
  const row = await db.takeResetAttempt(env, key, now, RESET_MAX_ATTEMPTS);
  if (!row) throw new HttpError("invalid_code");
  const ok = await safeEqual(await sha256Hex(`${key}:${normalizeResetCode(body.code)}`), row.code_hash);
  if (!ok) throw new HttpError("invalid_code");
  const freed = await freeAll(env, key);
  await db.deleteResetCode(env, key);
  return json({ ok: true, freed });
}

// MARK: Lemon Squeezy webhook

async function lemonWebhook(request, env) {
  const raw = await request.text();
  const sig = String(request.headers.get("X-Signature") || "").toLowerCase();
  if (!env.LS_WEBHOOK_SECRET || !(await safeEqual(await hmacSha256Hex(env.LS_WEBHOOK_SECRET, raw), sig))) {
    return fail("unauthorized", "Bad signature.");
  }
  let body;
  try {
    body = JSON.parse(raw);
  } catch {
    return fail("bad_request");
  }
  const name = String(body?.meta?.event_name || "");
  const data = body?.data || {};
  const attrs = data.attributes || {};
  const eventId = `lemonsqueezy:${name}:${data.id}`;
  if (await db.eventSeen(env, eventId)) return json({ ok: true, duplicate: true });
  if (env.LS_STORE_ID && attrs.store_id != null && String(attrs.store_id) !== String(env.LS_STORE_ID)) {
    return json({ ok: true, ignored: "other store" });
  }
  const now = nowSeconds(env);

  if (name === "order_created") {
    const plan = lemonPlan(attrs.first_order_item?.variant_id, env);
    if (plan) {
      const refunded = attrs.refunded === true || attrs.status === "refunded";
      await db.upsertOrder(env, { id: lsOrderId(data.id), provider: "lemonsqueezy", email: attrs.user_email, plan, status: refunded ? "refunded" : "paid" }, now);
      // A key that arrived before its order got a guessed plan: correct it now.
      await env.DB.prepare("UPDATE licenses SET plan = ?2, seats = ?3 WHERE provider = 'lemonsqueezy' AND order_ref = ?1")
        .bind(String(data.id), plan, SEATS[plan])
        .run();
    }
  } else if (name === "license_key_created") {
    if (env.LS_PRODUCT_ID && String(attrs.product_id) !== String(env.LS_PRODUCT_ID)) {
      await db.markEvent(env, eventId, now);
      return json({ ok: true, ignored: "other product" });
    }
    const key = normalizeKey(attrs.key);
    const order = attrs.order_id != null ? await db.getOrder(env, lsOrderId(attrs.order_id)) : null;
    const plan = order?.plan || (Number(attrs.activation_limit) >= SEATS.supporter ? "supporter" : "pro");
    const revoked = order?.status === "refunded" || attrs.disabled === true || attrs.status === "disabled";
    await db.upsertLicense(
      env,
      { key, provider: "lemonsqueezy", plan, seats: SEATS[plan], email: attrs.user_email, orderRef: attrs.order_id != null ? String(attrs.order_id) : null, status: revoked ? "revoked" : "active" },
      now,
    );
    if (!revoked && env.LS_WELCOME_EMAIL === "true" && isEmail(attrs.user_email)) {
      await sendEmail(env, { to: attrs.user_email, ...welcomeEmail(env, { plan }), idempotencyKey: `ls-welcome-${attrs.order_id}` });
    }
  } else if (name === "order_refunded") {
    // Full refunds only; a partial refund (a discount after the fact) keeps the licence.
    const full = attrs.refunded === true || attrs.status === "refunded";
    if (full) {
      await db.upsertOrder(env, { id: lsOrderId(data.id), provider: "lemonsqueezy", email: attrs.user_email, plan: lemonPlan(attrs.first_order_item?.variant_id, env), status: "refunded" }, now);
      await env.DB.prepare(
        "UPDATE licenses SET status = 'revoked', revoked_at = ?2, revoke_reason = 'refund' WHERE provider = 'lemonsqueezy' AND order_ref = ?1 AND status <> 'revoked'",
      )
        .bind(String(data.id), now)
        .run();
    }
  }
  await db.markEvent(env, eventId, now);
  return json({ ok: true });
}

// MARK: Mayar webhook → our own GOBLE code + Resend email

async function mayarWebhook(request, env, url) {
  const token = url.searchParams.get("token") || "";
  // Our URL token, plus Mayar's own X-Callback-Token header (per-merchant, shown in Mayar's webhook
  // settings) when MAYAR_CALLBACK_TOKEN is set.
  const callback = request.headers.get("X-Callback-Token") || "";
  const tokenOK =
    !!env.MAYAR_WEBHOOK_TOKEN &&
    (await safeEqual(token, env.MAYAR_WEBHOOK_TOKEN)) &&
    (!env.MAYAR_CALLBACK_TOKEN || (await safeEqual(callback, env.MAYAR_CALLBACK_TOKEN)));
  const raw = await request.text().catch(() => "");
  // Staging only (LOG_WEBHOOK_BODIES = "true"): record every call, before any check.
  if (env.LOG_WEBHOOK_BODIES === "true") {
    const headers = Object.fromEntries([...request.headers].filter(([k]) => !/^(cf-|x-forwarded|x-real|cookie|authorization)/i.test(k)));
    await debugLog(env, `mayar.webhook token=${token ? (tokenOK ? "ok" : "WRONG") : "MISSING"} ${request.method}`, JSON.stringify({ headers, raw: raw.slice(0, 8000) }));
  }
  if (!tokenOK) return fail("unauthorized");
  let body;
  try {
    body = JSON.parse(raw);
  } catch {
    return fail("bad_request");
  }
  const event = String(body?.event ?? body?.type ?? "");
  if (event !== "payment.received") return json({ ok: true, ignored: event || "no event" });
  const hinted = parseMayarTransaction(body);
  const txId = hinted?.id;
  if (!txId) {
    console.error("MAYAR WEBHOOK NOT PROCESSED (will retry): no transaction id in body. Check parseMayarTransaction.");
    return fail("server_error", "No transaction id; retry later."); // 5xx so Mayar retries once the parser is fixed
  }
  const eventId = `mayar:payment.received:${txId}`;
  const orderRef = `mayar:${txId}`;
  const now = nowSeconds(env);
  const byOrder = () => env.DB.prepare("SELECT * FROM licenses WHERE provider = 'goble' AND order_ref = ?1").bind(orderRef).first();

  let lic = await byOrder();
  if (lic?.email_sent_at) {
    await db.markEvent(env, eventId, now);
    return json({ ok: true, duplicate: true });
  }
  if (!lic) {
    // Never trust the webhook body: ask Mayar for the transaction. Anything we can't confirm answers
    // 5xx so Mayar retries (a buyer who paid must never be left without a key). 200 only for a
    // transaction Mayar confirms is not paid, or is for another product.
    const tx = await mayarFetchTransaction(txId, env);
    const retry = (why) => {
      console.error(`MAYAR WEBHOOK NOT PROCESSED (will retry) tx=${txId}: ${why}. Check MAYAR_TRANSACTION_PATH / parseMayarTransaction.`);
      return fail("upstream_error", `Transaction ${why}; retry later.`);
    };
    if (!tx) return retry("not found or unreadable");
    if (tx.id && tx.id !== txId) return retry(`id mismatch (${tx.id})`);
    if (tx.paid === null) return retry("has no recognised status");
    if (tx.paid === false) return json({ ok: true, ignored: "not paid" });
    if (!tx.productId) return retry("has no product id");
    const plan = mayarPlan(tx.productId, env);
    if (!plan) return json({ ok: true, ignored: "other product" });
    const email = (tx.email || hinted.email).toLowerCase();
    if (!isEmail(email)) return retry("has no customer email");
    // Unique (order_ref) for provider 'goble': a concurrent retry can't create a second code.
    await env.DB.prepare(
      `INSERT OR IGNORE INTO licenses (key, provider, plan, seats, email, order_ref, status, created_at)
       VALUES (?1, 'goble', ?2, ?3, ?4, ?5, 'active', ?6)`,
    )
      .bind(generateCode(), plan, SEATS[plan], email, orderRef, now)
      .run();
    lic = await byOrder();
    if (!lic) throw new Error(`mayar ${txId}: licence row missing after insert`);
  }
  if (lic.status !== "active") {
    await db.markEvent(env, eventId, now);
    return json({ ok: true, ignored: "revoked" });
  }
  const sent = await sendEmail(env, { to: lic.email, ...licenseEmail(env, lic), idempotencyKey: `mayar-${txId}` });
  if (!sent) return fail("server_error", "Licence email not sent yet; please retry."); // 500 → Mayar retries
  await env.DB.prepare("UPDATE licenses SET email_sent_at = ?2 WHERE key = ?1").bind(lic.key, now).run();
  await db.markEvent(env, eventId, now);
  return json({ ok: true });
}

// MARK: Creem webhook → our own GOBLE code + Resend email (global path; docs/LICENSING.md → Creem)
//
// Creem retries a failed delivery 5× over ~24 h with the same event id; a manual "resend" from the
// dashboard gets a NEW event id, so minting is deduplicated on the order id (order_ref
// 'creem:<ord_…>', unique for provider 'goble'), not only on the event id.

const creemOrderRef = (orderId) => `creem:${orderId}`;
const idOf = (v) => (v && typeof v === "object" ? v.id : v) ?? "";
const amount = (v) => (v == null || v === "" || !Number.isFinite(Number(v)) ? null : Number(v));

async function creemWebhook(request, env) {
  if (!env.CREEM_WEBHOOK_SECRET) return fail("not_found"); // Creem not configured on this deployment
  const raw = await request.text();
  const sig = String(request.headers.get("creem-signature") || "").trim().toLowerCase();
  if (!sig || !(await safeEqual(await hmacSha256Hex(env.CREEM_WEBHOOK_SECRET, raw), sig))) {
    return fail("unauthorized", "Bad signature.");
  }
  // Staging only (LOG_WEBHOOK_BODIES = "true"): raw body, after the signature check.
  if (env.LOG_WEBHOOK_BODIES === "true") await debugLog(env, "creem.webhook", raw.slice(0, 8000));
  let body;
  try {
    body = JSON.parse(raw);
  } catch {
    return fail("bad_request");
  }
  const type = String(body?.eventType || "");
  const obj = body?.object && typeof body.object === "object" ? body.object : {};
  const eventId = `creem:${body?.id || `${type}:${obj.id ?? ""}`}`;
  if (await db.eventSeen(env, eventId)) return json({ ok: true, duplicate: true });
  const now = nowSeconds(env);
  const done = async (extra = {}) => {
    await db.markEvent(env, eventId, now);
    return json({ ok: true, ...extra });
  };

  if (type === "checkout.completed") return creemCheckout(env, obj, now, done);

  if (type === "refund.created" || type === "dispute.created") {
    const dispute = type === "dispute.created";
    const orderId = String(idOf(obj.transaction?.order) || idOf(obj.order) || "");
    if (!orderId) {
      console.error(`CREEM ${type} ${obj.id}: no order id in body; licence NOT revoked. Revoke by hand (/admin/revoke).`);
      return done({ ignored: "no order id" });
    }
    if (!dispute) {
      if (obj.status != null && obj.status !== "succeeded") return done({ ignored: `refund ${obj.status}` });
      // Full refunds only; a partial refund (a goodwill discount) keeps the licence.
      // Careful with currencies: for a buyer charged in local currency (seen in test mode: an
      // Indonesian buyer), order.amount / currency are the USD list price while amount_paid is
      // in the charged currency (IDR). So only compare amounts that are in the same currency.
      const tx = obj.transaction || {};
      const order = obj.order || {};
      const paidTx = amount(tx.amount_paid);
      const refundedTx = amount(tx.refunded_amount);
      const paidOrder = amount(order.amount_paid);
      const refund = amount(obj.refund_amount);
      const refundCur = String(obj.refund_currency || "").toUpperCase();
      const listCur = String(order.currency || tx.currency || "").toUpperCase();
      const list = amount(order.amount ?? tx.amount);
      const net = list != null ? list - (amount(order.discount_amount) || 0) : null; // price after discount, before tax
      const full =
        tx.status === "refunded" || // Creem marks a fully refunded transaction
        (paidTx != null && refundedTx != null && refundedTx >= paidTx) || // same object, same currency
        (paidOrder != null && refund != null && refund >= paidOrder) || // refund in the charged currency
        (refundCur && refundCur === listCur && net != null && net > 0 && refund != null && refund >= net); // refund in the list currency
      if (!full) return done({ ignored: "partial refund" });
    }
    const plan = creemPlan(idOf(obj.order?.product), env);
    // Remember it first, so a checkout.completed that arrives later creates the licence revoked.
    await db.upsertOrder(env, { id: creemOrderRef(orderId), provider: "creem", email: obj.customer?.email, plan, status: dispute ? "disputed" : "refunded" }, now);
    await env.DB.prepare(
      "UPDATE licenses SET status = 'revoked', revoked_at = ?2, revoke_reason = ?3 WHERE provider = 'goble' AND order_ref = ?1 AND status <> 'revoked'",
    )
      .bind(creemOrderRef(orderId), now, dispute ? "creem dispute" : "creem refund")
      .run();
    return done();
  }

  return done({ ignored: type || "no event" });
}

async function creemCheckout(env, obj, now, done) {
  const order = obj.order && typeof obj.order === "object" ? obj.order : {};
  const orderId = String(order.id || "");
  if (!orderId) {
    console.error(`CREEM WEBHOOK NOT PROCESSED (will retry) checkout=${obj.id}: no order id in body.`);
    return fail("server_error", "No order id; retry later."); // 5xx: a paid buyer must never be dropped
  }
  if (order.status !== "paid" || (obj.status != null && obj.status !== "completed")) {
    return done({ ignored: "not paid" });
  }
  const orderRef = creemOrderRef(orderId);
  const byOrder = () => env.DB.prepare("SELECT * FROM licenses WHERE provider = 'goble' AND order_ref = ?1").bind(orderRef).first();

  let lic = await byOrder();
  if (lic?.email_sent_at) return done({ duplicate: true });
  if (!lic) {
    const plan = creemPlan(idOf(order.product) || idOf(obj.product), env);
    if (!plan) return done({ ignored: "other product" });
    const email = String(obj.customer?.email || "").trim().toLowerCase();
    if (!isEmail(email)) {
      console.error(`CREEM WEBHOOK NOT PROCESSED (will retry) order=${orderId}: no customer email.`);
      return fail("server_error", "No customer email; retry later.");
    }
    if (Number(obj.units) > 1) console.warn(`creem order ${orderId}: units=${obj.units}; issuing ONE ${plan} licence`);
    // One statement: unique (order_ref) for provider 'goble' stops a second code, and a refund or
    // dispute already recorded for this order makes the licence start revoked.
    await env.DB.prepare(
      `INSERT OR IGNORE INTO licenses (key, provider, plan, seats, email, order_ref, status, revoked_at, revoke_reason, created_at)
       SELECT ?1, 'goble', ?2, ?3, ?4, ?5,
         CASE WHEN o.status IN ('refunded', 'disputed') THEN 'revoked' ELSE 'active' END,
         CASE WHEN o.status IN ('refunded', 'disputed') THEN ?6 END,
         CASE o.status WHEN 'refunded' THEN 'creem refund' WHEN 'disputed' THEN 'creem dispute' END,
         ?6
       FROM (SELECT 1) LEFT JOIN orders o ON o.id = ?5`,
    )
      .bind(generateCode(), plan, SEATS[plan], email, orderRef, now)
      .run();
    lic = await byOrder();
    if (!lic) throw new Error(`creem ${orderId}: licence row missing after insert`);
  }
  if (lic.status !== "active") return done({ ignored: "revoked" });
  const sent = await sendEmail(env, { to: lic.email, ...licenseEmail(env, lic), idempotencyKey: `creem-${orderId}` });
  if (!sent) return fail("server_error", "Licence email not sent yet; please retry."); // 500 → Creem retries
  await env.DB.prepare("UPDATE licenses SET email_sent_at = ?2 WHERE key = ?1").bind(lic.key, now).run();
  return done();
}

// MARK: Admin

async function admin(request, env, url, path) {
  const auth = request.headers.get("Authorization") || "";
  if (!env.ADMIN_TOKEN) return fail("not_found");
  if (!(await safeEqual(auth, `Bearer ${env.ADMIN_TOKEN}`))) return fail("unauthorized");
  const now = nowSeconds(env);

  if (request.method === "GET" && path === "/admin/license") {
    if (url.searchParams.get("email")) {
      const rows = await env.DB.prepare("SELECT * FROM licenses WHERE email = ?1 COLLATE NOCASE ORDER BY created_at")
        .bind(url.searchParams.get("email").trim())
        .all();
      return json({ licenses: rows.results || [] });
    }
    const key = normalizeKey(url.searchParams.get("key"));
    const license = await db.getLicense(env, key);
    const activations = await db.activationsFor(env, key);
    if (!license && !activations.length) return fail("not_found");
    return json({ license, activations });
  }
  if (request.method !== "POST") return fail("not_found");
  let body;
  try {
    body = await request.json();
  } catch {
    return fail("bad_request");
  }
  const key = normalizeKey(body.key);

  if (path === "/admin/revoke" || path === "/admin/unrevoke") {
    const revoke = path === "/admin/revoke";
    if (!key) return fail("bad_request");
    if (!(await db.getLicense(env, key))) {
      // An LS key we never saw: record it so the revocation sticks.
      if (!revoke || keyKind(key) !== "lemonsqueezy") return fail("not_found");
      await db.upsertLicense(env, { key, provider: "lemonsqueezy", plan: "pro", seats: SEATS.pro, email: "" }, now);
    }
    await db.setRevoked(env, key, revoke, body.reason || (revoke ? "admin" : null), now);
    return json({ ok: true, license: await db.getLicense(env, key) });
  }
  if (path === "/admin/free") {
    if (!key) return fail("bad_request");
    return json({ ok: true, freed: await freeAll(env, key) });
  }
  if (path === "/admin/issue") {
    const email = String(body.email || "").trim().toLowerCase();
    const plan = body.plan === "supporter" ? "supporter" : "pro";
    if (!isEmail(email)) return fail("bad_request", "email required");
    // ref "mayar:<transaction id>" or "creem:<order id>" is kept as-is so a late Mayar webhook for that transaction finds
    // this key instead of minting another (reconciliation, docs/LICENSING.md).
    const ref = String(body.ref || "");
    const orderRef = /^(mayar|creem):./.test(ref) ? ref : `admin:${ref || hex(crypto.getRandomValues(new Uint8Array(8)))}`;
    await env.DB.prepare(
      `INSERT OR IGNORE INTO licenses (key, provider, plan, seats, email, order_ref, status, created_at)
       VALUES (?1, 'goble', ?2, ?3, ?4, ?5, 'active', ?6)`,
    )
      .bind(generateCode(), plan, SEATS[plan], email, orderRef, now)
      .run();
    const lic = await env.DB.prepare("SELECT * FROM licenses WHERE provider = 'goble' AND order_ref = ?1").bind(orderRef).first();
    let emailed = !!lic.email_sent_at;
    if (body.sendEmail !== false && !emailed) {
      emailed = await sendEmail(env, { to: email, ...licenseEmail(env, lic), idempotencyKey: `admin-${orderRef}` });
      if (emailed) await env.DB.prepare("UPDATE licenses SET email_sent_at = ?2 WHERE key = ?1").bind(lic.key, now).run();
    }
    return json({ ok: true, key: lic.key, plan: lic.plan, seats: lic.seats, email: lic.email, emailed });
  }
  return fail("not_found");
}
