import { test } from "node:test";
import assert from "node:assert/strict";
import { buildPayload, publicKeyBase64, signToken, verifyToken, TOKEN_LIFETIME } from "../src/token.js";
import { CROCKFORD, GOBLE_CODE, generateCode, hmacSha256Hex, normalizeKey, safeEqual } from "../src/util.js";
import { FetchMock, call, makeEnv } from "./helpers.js";

test("token: sign → verify round-trip carries exp = issued + 30 days and v = 2", async () => {
  const { env } = makeEnv();
  const payload = buildPayload({ plan: "pro", email: "a@b.co", seats: 2, device: "d".repeat(32), provider: "goble", instance: "gb_x", key: "GOBLE-AAAA-BBBB-CCCC-DDDD" }, 1_000);
  const token = await signToken(payload, env);
  const back = await verifyToken(token, env);
  assert.deepEqual(back, payload);
  assert.equal(back.exp, 1_000 + TOKEN_LIFETIME);
  assert.equal(TOKEN_LIFETIME, 30 * 86_400);
  assert.equal(back.v, 2);
  assert.equal(back.keyHint, "DDDD");
});

test("token: tampered payload, tampered signature, foreign key and junk are rejected", async () => {
  const { env } = makeEnv();
  const token = await signToken({ plan: "pro", device: "x" }, env);
  const [p, s] = token.split(".");
  const forged = Buffer.from(JSON.stringify({ plan: "supporter", device: "x" })).toString("base64url");
  assert.equal(await verifyToken(`${forged}.${s}`, env), null);
  const flipped = s.slice(0, -2) + (s.at(-2) === "A" ? "B" : "A") + s.at(-1);
  assert.equal(await verifyToken(`${p}.${flipped}`, env), null);
  const { env: other } = makeEnv({ LICENSE_PRIVATE_KEY: (await import("./helpers.js").then((m) => m.makeKeypair())).privateKey });
  assert.equal(await verifyToken(token, other), null);
  for (const junk of ["", "abc", "a.b.c", null, undefined, "!!.??"]) assert.equal(await verifyToken(junk, env), null);
});

test("token: public key is derived from the private key (no LICENSE_PUBLIC_KEY secret needed)", async () => {
  const { env, publicKey } = makeEnv();
  assert.equal(await publicKeyBase64(env), publicKey);
});

test("codes: GOBLE-XXXX-XXXX-XXXX-XXXX, Crockford alphabet, unique", () => {
  const seen = new Set();
  for (let i = 0; i < 2000; i++) {
    const c = generateCode();
    assert.match(c, GOBLE_CODE);
    assert.doesNotMatch(c.slice(6), /[ILOU]/);
    seen.add(c);
  }
  assert.equal(seen.size, 2000);
  assert.equal(CROCKFORD.length, 32);
});

test("codes: pasted variations normalize to the canonical code", () => {
  const c = "GOBLE-7K2M-QX9P-0R1T-VW3Z";
  assert.equal(normalizeKey(c), c);
  assert.equal(normalizeKey(" goble 7k2m qx9p 0r1t vw3z "), c);
  assert.equal(normalizeKey("GOBLE7K2MQX9PORITVW3Z"), c); // O→0, I→1
  assert.equal(normalizeKey("6f1b2c3d-1111-2222-3333-444455556666"), "6F1B2C3D-1111-2222-3333-444455556666");
});

test("safeEqual: equal, different, different length, non-strings", async () => {
  assert.equal(await safeEqual("abc", "abc"), true);
  assert.equal(await safeEqual("abc", "abd"), false);
  assert.equal(await safeEqual("abc", "abcd"), false);
  assert.equal(await safeEqual(undefined, "abc"), false);
});

test("LS webhook signature: valid accepted, missing/invalid/tampered rejected with 401", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    const raw = JSON.stringify({ meta: { event_name: "subscription_created" }, data: { id: "1", attributes: {} } });
    const sig = await hmacSha256Hex(env.LS_WEBHOOK_SECRET, raw);
    assert.equal((await call(env, "/webhook/lemonsqueezy", { raw, headers: { "X-Signature": sig } })).status, 200);
    assert.equal((await call(env, "/webhook/lemonsqueezy", { raw })).status, 401);
    assert.equal((await call(env, "/webhook/lemonsqueezy", { raw, headers: { "X-Signature": "00".repeat(32) } })).status, 401);
    const tampered = raw.replace('"1"', '"2"');
    const r = await call(env, "/webhook/lemonsqueezy", { raw: tampered, headers: { "X-Signature": sig } });
    assert.equal(r.status, 401);
    assert.equal(r.data.error, "unauthorized");
    const wrongSecret = await hmacSha256Hex("other-secret", raw);
    assert.equal((await call(env, "/webhook/lemonsqueezy", { raw, headers: { "X-Signature": wrongSecret } })).status, 401);
    // No secret configured → nothing is accepted.
    const { env: bare } = makeEnv({ LS_WEBHOOK_SECRET: "" });
    assert.equal((await call(bare, "/webhook/lemonsqueezy", { raw, headers: { "X-Signature": sig } })).status, 401);
  } finally {
    fm.restore();
  }
});

test("Mayar webhook token: wrong or missing token is 401", async () => {
  const { env } = makeEnv();
  const body = { event: "payment.received", data: { id: "tx1" } };
  assert.equal((await call(env, "/webhook/mayar?token=nope", { body })).status, 401);
  assert.equal((await call(env, "/webhook/mayar", { body })).status, 401);
});

test("health + unknown routes + malformed JSON use the JSON error shape", async () => {
  const { env } = makeEnv();
  assert.deepEqual((await call(env, "/health", { method: "GET" })).data, { ok: true });
  const nf = await call(env, "/nope", { body: {} });
  assert.equal(nf.status, 404);
  assert.equal(nf.data.error, "not_found");
  const bad = await call(env, "/activate", { raw: "{not json" });
  assert.equal(bad.status, 400);
  assert.equal(bad.data.error, "bad_request");
  assert.equal(typeof bad.data.message, "string");
});
