// Small helpers shared by the Worker: JSON replies, encodings, constant-time compares, codes.

export const SEATS = { pro: 2, supporter: 5 };
export const DAY = 86_400; // seconds

/** Error codes the app maps to messages (GobleNotch/Core/Pro/ProStore.swift). */
export const ERRORS = {
  bad_request: [400, "The request was malformed. Please update Goble Notch."],
  invalid_key: [400, "This licence key isn't valid. Check your receipt email, or use “Resend my key”."],
  // The token's signature doesn't match the server's key. The app only keeps tokens it verified
  // with its own public key, so this means a server key mismatch, never "your licence is gone".
  invalid_token: [400, "The licence server couldn't check this licence right now. Please try again later."],
  invalid_code: [400, "That reset code is wrong or has expired. Request a new one."],
  revoked: [403, "This licence was refunded or revoked."],
  not_activated: [403, "This Mac's seat was freed. Paste your key again to reactivate."],
  seats_full: [409, "This key is already active on all its Macs."],
  unauthorized: [401, "Unauthorized."],
  not_found: [404, "Not found."],
  rate_limited: [429, "Too many tries. Please wait a few minutes and try again."],
  upstream_error: [502, "The store's licence service didn't answer. Please try again in a minute."],
  server_error: [500, "The licence server had a problem. Please try again in a minute."],
};

export function json(obj, status = 200, headers = {}) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store", ...headers },
  });
}

/** { error: code, message } with the code's HTTP status. */
export function fail(code, message, extraHeaders) {
  const [status, fallback] = ERRORS[code] || ERRORS.server_error;
  return json({ error: code, message: message || fallback }, status, extraHeaders);
}

/** Thrown from handlers to short-circuit with a coded error. */
export class HttpError extends Error {
  constructor(code, message) {
    super(message || code);
    this.code = code;
    this.publicMessage = message;
  }
}

export function nowSeconds(env) {
  return Math.floor((env.__clock ? env.__clock() : Date.now()) / 1000);
}

// MARK: Encodings

const te = new TextEncoder();
export const utf8 = (s) => te.encode(s);

export function b64decode(s) {
  return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
}

export function b64encode(bytes) {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin);
}

export function b64url(bytes) {
  return b64encode(bytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function b64urlDecode(s) {
  s = String(s).replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  return b64decode(s);
}

export function hex(bytes) {
  return [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export async function sha256Hex(s) {
  return hex(await crypto.subtle.digest("SHA-256", utf8(s)));
}

// MARK: Constant-time

/**
 * Constant-time string compare. Both sides are hashed first, so neither the length nor the
 * position of the first differing byte leaks through timing.
 */
export async function safeEqual(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const [x, y] = await Promise.all([crypto.subtle.digest("SHA-256", utf8(a)), crypto.subtle.digest("SHA-256", utf8(b))]);
  const ax = new Uint8Array(x);
  const by = new Uint8Array(y);
  let diff = a.length === b.length ? 0 : 1;
  for (let i = 0; i < ax.length; i++) diff |= ax[i] ^ by[i];
  return diff === 0;
}

export async function hmacSha256Hex(secret, body) {
  const key = await crypto.subtle.importKey("raw", utf8(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(await crypto.subtle.sign("HMAC", key, typeof body === "string" ? utf8(body) : body));
}

// MARK: Licence codes: GOBLE-XXXX-XXXX-XXXX-XXXX (Crockford base32, 80 random bits)

// Crockford's alphabet: no I, L, O or U, so nothing reads as 1/0 or spells words.
export const CROCKFORD = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
export const GOBLE_CODE = /^GOBLE-[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}-[0-9A-HJKMNP-TV-Z]{4}$/;
export const LS_KEY = /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/i;

export function randomChars(n) {
  const bytes = crypto.getRandomValues(new Uint8Array(n));
  let out = "";
  for (const b of bytes) out += CROCKFORD[b & 31]; // 256 % 32 == 0 → no modulo bias
  return out;
}

export function generateCode() {
  const r = randomChars(16);
  return `GOBLE-${r.slice(0, 4)}-${r.slice(4, 8)}-${r.slice(8, 12)}-${r.slice(12, 16)}`;
}

/**
 * Canonical form of whatever the user pasted. GOBLE codes tolerate lower case, spaces, missing
 * dashes and the usual look-alikes (O→0, I/L→1). LS keys are upper-cased. Anything else is
 * returned trimmed (a Mayar-native code).
 */
export function normalizeKey(raw) {
  const s = String(raw || "").trim();
  if (LS_KEY.test(s)) return s.toUpperCase();
  const compact = s.toUpperCase().replace(/[\s-]/g, "");
  if (compact.startsWith("GOBLE") && compact.length === 21) {
    const body = compact.slice(5).replace(/O/g, "0").replace(/[IL]/g, "1");
    const code = `GOBLE-${body.slice(0, 4)}-${body.slice(4, 8)}-${body.slice(8, 12)}-${body.slice(12, 16)}`;
    if (GOBLE_CODE.test(code)) return code;
  }
  return s;
}

export function keyKind(key) {
  if (GOBLE_CODE.test(key)) return "goble";
  if (LS_KEY.test(key)) return "lemonsqueezy";
  return "mayar";
}

export function isEmail(s) {
  return typeof s === "string" && s.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s);
}

/**
 * The buyer's IP, for rate limits. Behind our VPS proxy (licence.famaulana.com → nginx → Worker)
 * CF-Connecting-IP is the VPS, so the proxy sends the real IP in X-Goble-Client-IP together with
 * X-Goble-Proxy = PROXY_SECRET. The header is trusted only when that secret matches.
 */
export async function clientIP(request, env = {}) {
  const forwarded = request.headers.get("X-Goble-Client-IP");
  const secret = request.headers.get("X-Goble-Proxy");
  if (forwarded && secret && env.PROXY_SECRET && (await safeEqual(secret, env.PROXY_SECRET))) {
    const ip = forwarded.split(",")[0].trim();
    if (/^[0-9a-fA-F:.]{2,45}$/.test(ip)) return ip;
  }
  return request.headers.get("CF-Connecting-IP") || "unknown";
}
