// Ed25519 licence tokens: base64url(payload JSON) "." base64url(signature of those bytes).
//
// Payload (v2): { v, plan, email, seats, device, provider, instance, keyHint, issued, exp }
// `exp` = issued + 30 days. The app renews silently via /refresh in the last 7 days and keeps
// Pro for 14 days past exp when it can't reach the server (see docs/LICENSING.md).

import { b64decode, b64url, b64urlDecode, utf8, DAY } from "./util.js";

export const TOKEN_VERSION = 2;
export const TOKEN_LIFETIME = 30 * DAY;

const keyCache = new Map();

async function privateKey(env) {
  const pem = String(env.LICENSE_PRIVATE_KEY || "");
  if (!pem) throw new Error("LICENSE_PRIVATE_KEY is not set");
  const cached = keyCache.get(pem);
  if (cached) return cached;
  // Extractable so the public half can be read back as JWK (no separate public-key secret needed).
  const key = await crypto.subtle.importKey("pkcs8", b64decode(pem), { name: "Ed25519" }, true, ["sign"]);
  keyCache.set(pem, key);
  return key;
}

/** Raw 32-byte public key as base64: LICENSE_PUBLIC_KEY if set, otherwise derived from the private key. */
export async function publicKeyBase64(env) {
  if (env.LICENSE_PUBLIC_KEY) return env.LICENSE_PUBLIC_KEY;
  const jwk = await crypto.subtle.exportKey("jwk", await privateKey(env));
  return btoa(String.fromCharCode(...b64urlDecode(jwk.x)));
}

export async function signToken(payload, env) {
  const bytes = utf8(JSON.stringify(payload));
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "Ed25519" }, await privateKey(env), bytes));
  return `${b64url(bytes)}.${b64url(sig)}`;
}

/**
 * The payload if the signature is ours, else null. Does NOT check exp: /refresh accepts expired tokens.
 * Only a malformed token or a bad signature returns null. A missing or malformed signing key is a
 * server configuration error and THROWS (→ 500 server_error), so it can never look like "invalid
 * licence" to the app.
 */
export async function verifyToken(token, env) {
  const key = await crypto.subtle.importKey("raw", b64decode(await publicKeyBase64(env)), { name: "Ed25519" }, false, ["verify"]);
  const parts = String(token || "").split(".");
  if (parts.length !== 2 || !parts[0] || !parts[1]) return null;
  let bytes, sig;
  try {
    bytes = b64urlDecode(parts[0]);
    sig = b64urlDecode(parts[1]);
  } catch {
    return null;
  }
  let ok = false;
  try {
    ok = await crypto.subtle.verify({ name: "Ed25519" }, key, sig, bytes); // key is valid here; only input can fail
  } catch {
    return null;
  }
  if (!ok) return null;
  try {
    const payload = JSON.parse(new TextDecoder().decode(bytes));
    return payload && typeof payload === "object" ? payload : null;
  } catch {
    return null;
  }
}

export function buildPayload({ plan, email, seats, device, provider, instance, key }, issued) {
  return {
    v: TOKEN_VERSION,
    plan,
    email: email || "",
    seats,
    device,
    provider,
    instance,
    keyHint: String(key).slice(-4),
    issued,
    exp: issued + TOKEN_LIFETIME,
  };
}
