// Test harness: the real Worker + the real SQL migrations on an in-memory SQLite (sql.js),
// wrapped in a minimal D1-compatible API, with outbound fetch (LS, Mayar, Resend) mocked.

import { readFileSync, readdirSync } from "node:fs";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import worker from "../src/index.js";

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
const initSqlJs = require("sql.js");
const SQL = await initSqlJs();

/** Each statement yields to the event loop first, like a real network round-trip to D1. */
const tick = () => new Promise((r) => setImmediate(r));

class Statement {
  constructor(db, sql, params = []) {
    this.db = db;
    this.sql = sql;
    this.params = params;
  }
  bind(...params) {
    for (const p of params) if (p === undefined) throw new Error(`D1_TYPE_ERROR: undefined bound in ${this.sql}`);
    return new Statement(this.db, this.sql, params);
  }
  _exec() {
    const stmt = this.db.prepare(this.sql);
    try {
      stmt.bind(this.params);
      const rows = [];
      while (stmt.step()) rows.push(stmt.getAsObject());
      return { results: rows, meta: { changes: this.db.getRowsModified() } };
    } finally {
      stmt.free();
    }
  }
  async all() {
    await tick();
    return { success: true, ...this._exec() };
  }
  async run() {
    await tick();
    return { success: true, ...this._exec() };
  }
  async first(col) {
    await tick();
    const row = this._exec().results[0] ?? null;
    return col ? (row ? row[col] : null) : row;
  }
}

export class FakeD1 {
  constructor() {
    this.db = new SQL.Database();
    const dir = join(here, "..", "migrations");
    for (const f of readdirSync(dir).filter((f) => f.endsWith(".sql")).sort()) this.db.exec(readFileSync(join(dir, f), "utf8"));
  }
  prepare(sql) {
    return new Statement(this.db, sql);
  }
  async batch(stmts) {
    await tick();
    this.db.exec("BEGIN");
    try {
      const out = stmts.map((s) => s._exec());
      this.db.exec("COMMIT");
      return out;
    } catch (e) {
      this.db.exec("ROLLBACK");
      throw e;
    }
  }
  rows(sql, params = []) {
    return new Statement(this.db, sql, params)._exec().results;
  }
}

// MARK: Keys

export async function makeKeypair() {
  const kp = await crypto.subtle.generateKey({ name: "Ed25519" }, true, ["sign", "verify"]);
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", kp.privateKey));
  const raw = new Uint8Array(await crypto.subtle.exportKey("raw", kp.publicKey));
  return { privateKey: Buffer.from(pkcs8).toString("base64"), publicKey: Buffer.from(raw).toString("base64") };
}

const keys = await makeKeypair();

// MARK: Outbound fetch mock

export class FetchMock {
  constructor() {
    this.calls = [];
    this.handlers = [];
    this.original = globalThis.fetch;
    globalThis.fetch = async (input, init = {}) => {
      const url = typeof input === "string" ? input : input.url;
      const call = { url, method: init.method || "GET", headers: init.headers || {}, body: init.body };
      this.calls.push(call);
      for (const [match, handler] of this.handlers) {
        if (match(url, call)) {
          const r = await handler(call);
          if (r instanceof Response) return r;
          return new Response(JSON.stringify(r.body ?? r), { status: r.status ?? 200, headers: { "Content-Type": "application/json" } });
        }
      }
      throw new Error(`unmocked fetch ${url}`);
    };
  }
  on(match, handler) {
    const m = typeof match === "string" ? (url) => url.includes(match) : match;
    this.handlers.unshift([m, handler]);
    return this;
  }
  emails() {
    return this.calls.filter((c) => c.url === "https://api.resend.com/emails").map((c) => ({ ...JSON.parse(c.body), headers: c.headers }));
  }
  restore() {
    globalThis.fetch = this.original;
  }
}

// MARK: Env + request helpers

export function makeEnv(overrides = {}) {
  const clock = { now: Date.UTC(2026, 11, 1) };
  const env = {
    DB: new FakeD1(),
    LICENSE_PRIVATE_KEY: keys.privateKey,
    LS_STORE_ID: "111",
    LS_PRO_VARIANT_ID: "201",
    LS_SUPPORTER_VARIANT_ID: "202",
    MAYAR_PRO_PRODUCT_ID: "mayar-pro",
    MAYAR_SUPPORTER_PRODUCT_ID: "mayar-sup",
    MAYAR_API_BASE: "https://api.mayar.test",
    MAYAR_API_KEY: "mayar-secret",
    MAYAR_WEBHOOK_TOKEN: "hook-token-123",
    LS_WEBHOOK_SECRET: "ls-signing-secret",
    RESEND_API_KEY: "re_test",
    EMAIL_FROM: "Goble Notch <pro@example.com>",
    SUPPORT_EMAIL: "support@example.com",
    APP_NAME: "Goble Notch",
    ADMIN_TOKEN: "admin-token-xyz",
    __clock: () => clock.now,
    ...overrides,
  };
  return { env, clock, publicKey: keys.publicKey };
}

/** Calls the Worker and waits for any ctx.waitUntil work, like the runtime would before tests look. */
export async function call(env, path, { method = "POST", body, headers = {}, raw, ip = "203.0.113.7" } = {}) {
  const pending = [];
  const ctx = { waitUntil: (p) => pending.push(p) };
  const init = { method, headers: { "CF-Connecting-IP": ip, ...headers } };
  if (raw !== undefined) init.body = raw;
  else if (body !== undefined) {
    init.body = JSON.stringify(body);
    init.headers["Content-Type"] = "application/json";
  }
  const res = await worker.fetch(new Request(`https://license.test${path}`, init), env, ctx);
  await Promise.all(pending);
  const text = await res.text();
  let data;
  try {
    data = JSON.parse(text);
  } catch {
    data = text;
  }
  return { status: res.status, data };
}

export const DEVICE_A = "a".repeat(32);
export const DEVICE_B = "b".repeat(32);
export const DEVICE_C = "c".repeat(32);
export const device = (i) => i.toString(16).padStart(32, "0");

export function decodeToken(token) {
  const [p] = token.split(".");
  return JSON.parse(Buffer.from(p, "base64url").toString("utf8"));
}

/** Stub for LS's public License API, keeping its own instance list per key. */
export function lemonStub(fetchMock, { keys: lsKeys, storeId = 111 }) {
  const instances = new Map(); // key → Set(instance ids)
  let n = 0;
  const reply = (key, extra) => {
    const k = lsKeys[key];
    return {
      license_key: { id: 1, status: k.status || "active", key, activation_limit: k.limit, activation_usage: instances.get(key)?.size || 0 },
      meta: { store_id: storeId, order_id: k.orderId, variant_id: k.variantId, customer_email: k.email },
      ...extra,
    };
  };
  fetchMock.on("api.lemonsqueezy.com/v1/licenses/", (c) => {
    const action = c.url.split("/").pop();
    const f = Object.fromEntries(new URLSearchParams(c.body));
    const k = lsKeys[f.license_key];
    if (!k) return { status: 404, body: { valid: false, activated: false, error: "license_key not found" } };
    const set = instances.get(f.license_key) || new Set();
    instances.set(f.license_key, set);
    if (k.status === "disabled") return { status: 400, body: { ...reply(f.license_key), valid: false, activated: false, error: "This license key is disabled." } };
    if (action === "activate") {
      if (set.size >= k.limit) return { status: 400, body: { ...reply(f.license_key), activated: false, error: "This license key has reached the activation limit." } };
      const id = `inst-${++n}`;
      set.add(id);
      return reply(f.license_key, { activated: true, error: null, instance: { id, name: f.instance_name } });
    }
    if (action === "validate") {
      if (f.instance_id && !set.has(f.instance_id)) return { status: 404, body: { ...reply(f.license_key), valid: false, error: "license_key instance not found" } };
      return reply(f.license_key, { valid: true, error: null });
    }
    if (action === "deactivate") {
      const had = set.delete(f.instance_id);
      return had ? reply(f.license_key, { deactivated: true, error: null }) : { status: 404, body: { deactivated: false, error: "license_key instance not found" } };
    }
    return { status: 404, body: {} };
  });
  return instances;
}

export function resendStub(fetchMock, status = 200) {
  let n = 0;
  fetchMock.on("api.resend.com/emails", () => ({ status, body: status < 300 ? { id: `email-${++n}` } : { message: "fail" } }));
}
