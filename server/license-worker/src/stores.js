// Calls to the stores: Lemon Squeezy's public License API and Mayar's API (plus Creem plan mapping).
// Every function here returns plain data; HTTP/network failures throw UpstreamError so the
// caller can answer `upstream_error` (the app treats that like being offline, never as revoked).

import { SEATS } from "./util.js";

export class UpstreamError extends Error {}

// MARK: Lemon Squeezy (public License API, no API key, form-encoded)
// https://docs.lemonsqueezy.com/api/license-api

export async function lemon(action, fields) {
  let res;
  try {
    res = await fetch(`https://api.lemonsqueezy.com/v1/licenses/${action}`, {
      method: "POST",
      headers: { Accept: "application/json", "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams(fields),
    });
  } catch (e) {
    throw new UpstreamError(`lemonsqueezy ${action}: ${e.message}`);
  }
  let body = null;
  try {
    body = await res.json();
  } catch {
    // handled below
  }
  if (res.ok && body && typeof body === "object") return { ...body, httpStatus: res.status };
  // LS answers a judgement about the key (not found, disabled, limit reached) with 400/404/422 and
  // its usual JSON body: `error` plus the action's flag. Anything else (401/403/429/5xx, HTML,
  // missing fields) says nothing about the key → UpstreamError, so no licence is ever dropped for it.
  const recognised =
    [400, 404, 422].includes(res.status) &&
    body &&
    typeof body.error === "string" &&
    ("valid" in body || "activated" in body || "deactivated" in body || "license_key" in body);
  if (!recognised) throw new UpstreamError(`lemonsqueezy ${action}: HTTP ${res.status}`);
  return { ...body, httpStatus: res.status };
}

/** LS explicitly says the key (or the instance) doesn't exist. */
export function lemonNotFound(r) {
  return r?.httpStatus === 404 || /not found/i.test(String(r?.error || ""));
}

export function lemonPlan(variantId, env) {
  const v = String(variantId ?? "");
  if (v && v === String(env.LS_SUPPORTER_VARIANT_ID || "")) return "supporter";
  if (v && v === String(env.LS_PRO_VARIANT_ID || "")) return "pro";
  return null;
}

/** Plan from an LS License API reply: variant id first, activation limit as a fallback. */
export function lemonPlanFromReply(r, env) {
  return lemonPlan(r?.meta?.variant_id, env) || (Number(r?.license_key?.activation_limit) >= SEATS.supporter ? "supporter" : "pro");
}

export function lemonSameStore(r, env) {
  return !env.LS_STORE_ID || String(r?.meta?.store_id) === String(env.LS_STORE_ID);
}

/** LS says the key itself is disabled/expired (refund, manual disable) rather than just "wrong". */
export function lemonKeyDisabled(r) {
  const status = String(r?.license_key?.status || "").toLowerCase();
  return status === "disabled" || status === "expired" || /disabled/i.test(String(r?.error || ""));
}

// MARK: Mayar

export function mayarPlan(productId, env) {
  const p = String(productId ?? "");
  if (p && p === String(env.MAYAR_SUPPORTER_PRODUCT_ID || "")) return "supporter";
  if (p && p === String(env.MAYAR_PRO_PRODUCT_ID || "")) return "pro";
  return null;
}

// MARK: Creem (merchant of record; webhooks only, no API calls needed)

/** Plan for a Creem product id (CREEM_PRO_PRODUCT_ID / CREEM_SUPPORTER_PRODUCT_ID), or null. */
export function creemPlan(productId, env) {
  const p = String(productId ?? "");
  if (p && p === String(env.CREEM_SUPPORTER_PRODUCT_ID || "")) return "supporter";
  if (p && p === String(env.CREEM_PRO_PRODUCT_ID || "")) return "pro";
  return null;
}

/**
 * Re-fetches a transaction from Mayar so a forged webhook can't mint a code.
 * Endpoint: {MAYAR_API_BASE}{MAYAR_TRANSACTION_PATH with {id} replaced}.
 * Returns the parsed transaction, or null when Mayar says it doesn't exist.
 */
export async function mayarFetchTransaction(id, env) {
  const base = env.MAYAR_API_BASE || "https://api.mayar.id";
  const path = (env.MAYAR_TRANSACTION_PATH || "/hl/v1/transactions/{id}").replace("{id}", encodeURIComponent(id));
  let res;
  try {
    res = await fetch(`${base}${path}`, {
      headers: { Authorization: `Bearer ${env.MAYAR_API_KEY}`, Accept: "application/json" },
    });
  } catch (e) {
    throw new UpstreamError(`mayar transaction: ${e.message}`);
  }
  const text = await res.text().catch(() => "");
  if (env.LOG_WEBHOOK_BODIES === "true") await debugLog(env, `mayar.transaction ${res.status} ${path}`, text.slice(0, 8000));
  if (res.status === 404) return null;
  if (!res.ok) throw new UpstreamError(`mayar transaction: HTTP ${res.status}`);
  let data = null;
  try { data = JSON.parse(text); } catch {}
  return parseMayarTransaction(data);
}

/**
 * The ONLY place that knows Mayar's transaction shape.
 *
 * TODO(owner): confirm the response shape against the Mayar sandbox (api.mayar.club) with
 * `wrangler tail` before launch, then trim the fallbacks below to the real field names.
 * Accepted today: the object at `data` (or `data[0]`, or the top level), with
 *   id:        id | transactionId
 *   status:    status ∈ {SUCCESS, PAID, SETTLED, settlement, true} → paid;
 *              {PENDING, UNPAID, FAILED, EXPIRED, CANCELLED, REFUNDED, false} → not paid; else null
 *   productId: productId | product.id | items[0].productId | paymentLinkId
 *   email:     customerEmail | customer.email | email
 *   name:      customerName | customer.name | name
 * Also used on the webhook body itself (same fallbacks) to read the transaction id.
 */
export function parseMayarTransaction(j) {
  if (!j || typeof j !== "object") return null;
  let d = j.data ?? j;
  if (Array.isArray(d)) d = d[0];
  if (!d || typeof d !== "object") return null;
  const rawStatus = d.status ?? d.transactionStatus ?? d.paymentStatus;
  const status = String(rawStatus ?? "").toLowerCase();
  // true = paid, false = a status we recognise as not paid, null = no/unknown status (shape mismatch).
  const paid =
    rawStatus === true || ["success", "paid", "settled", "settlement", "completed"].includes(status)
      ? true
      : rawStatus === false || ["pending", "unpaid", "failed", "expired", "cancelled", "canceled", "refunded"].includes(status)
        ? false
        : null;
  return {
    id: String(d.id ?? d.transactionId ?? ""),
    paid,
    productId: String(d.productId ?? d.product?.id ?? d.items?.[0]?.productId ?? d.paymentLinkId ?? ""),
    email: String(d.customerEmail ?? d.customer?.email ?? d.email ?? "").trim(),
    name: String(d.customerName ?? d.customer?.name ?? d.name ?? "").trim(),
  };
}

/**
 * Mayar-native licence codes ("Software License" products). Kept for compatibility only: our own
 * GOBLE codes are the primary Mayar path. Returns { plan, email } or null when not valid.
 */
export async function mayarVerifyNativeCode(licenseCode, env) {
  if (!env.MAYAR_API_KEY) return null;
  const base = env.MAYAR_API_BASE || "https://api.mayar.id";
  const products = [
    ["pro", env.MAYAR_PRO_PRODUCT_ID],
    ["supporter", env.MAYAR_SUPPORTER_PRODUCT_ID],
  ].filter(([, id]) => id);
  for (const [plan, productId] of products) {
    let res;
    try {
      res = await fetch(`${base}/software/v2/license/verify`, {
        method: "POST",
        headers: { Authorization: `Bearer ${env.MAYAR_API_KEY}`, "Content-Type": "application/json" },
        body: JSON.stringify({ licenseCode, productId }),
      });
    } catch (e) {
      throw new UpstreamError(`mayar verify: ${e.message}`);
    }
    if (res.status >= 500) throw new UpstreamError(`mayar verify: HTTP ${res.status}`);
    if (!res.ok) continue;
    const j = await res.json().catch(() => ({}));
    const lic = j?.data?.licenseCode ?? j?.licenseCode ?? j?.data ?? {};
    const record = Array.isArray(lic) ? lic[0] : lic;
    const status = String(record?.status || "").toUpperCase();
    const expires = record?.expiredAt ? Date.parse(record.expiredAt) : NaN;
    if (status === "ACTIVE" && (isNaN(expires) || expires > Date.now())) {
      return { plan, email: record?.customer?.email ?? j?.data?.customer?.email ?? "" };
    }
  }
  return null;
}

/** Staging diagnostics (LOG_WEBHOOK_BODIES = "true"): keep a raw payload in D1 debug_log. Never throws. */
export async function debugLog(env, kind, body) {
  console.log(kind, String(body).slice(0, 2000));
  try {
    await env.DB.prepare("INSERT INTO debug_log (at, kind, body) VALUES (?1, ?2, ?3)").bind(Date.now(), kind, String(body)).run();
  } catch (e) {
    console.error(`debug_log: ${e.message}`);
  }
}
