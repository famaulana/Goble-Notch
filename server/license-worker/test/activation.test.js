import { test } from "node:test";
import assert from "node:assert/strict";
import { verifyToken } from "../src/token.js";
import { DEVICE_A, DEVICE_B, DEVICE_C, FetchMock, call, decodeToken, device, lemonStub, makeEnv, makeKeypair, resendStub } from "./helpers.js";

async function issue(env, plan = "pro", email = "buyer@example.com") {
  const fm = new FetchMock();
  try {
    resendStub(fm);
    const r = await call(env, "/admin/issue", { body: { email, plan }, headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` } });
    assert.equal(r.status, 200, JSON.stringify(r.data));
    return r.data.key;
  } finally {
    fm.restore();
  }
}

const activate = (env, key, dev, ip) => call(env, "/activate", { body: { key, device: dev, deviceName: "Test Mac" }, ip });

test("GOBLE code: activates with a token that verifies, has exp and the right plan", async () => {
  const { env, clock } = makeEnv();
  const key = await issue(env, "supporter");
  const r = await activate(env, key, DEVICE_A);
  assert.equal(r.status, 200, JSON.stringify(r.data));
  const p = await verifyToken(r.data.token, env);
  assert.equal(p.plan, "supporter");
  assert.equal(p.seats, 5);
  assert.equal(p.device, DEVICE_A);
  assert.equal(p.provider, "goble");
  assert.equal(p.issued, Math.floor(clock.now / 1000));
  assert.equal(p.exp, p.issued + 30 * 86_400);
  assert.equal(p.keyHint, key.slice(-4));
});

test("seats: Pro = 2 Macs; a third is seats_full; the same Mac again reuses its seat", async () => {
  const { env } = makeEnv();
  const key = await issue(env);
  const a = await activate(env, key, DEVICE_A);
  assert.equal(a.status, 200);
  assert.equal((await activate(env, key, DEVICE_B)).status, 200);
  const c = await activate(env, key, DEVICE_C);
  assert.equal(c.status, 409);
  assert.equal(c.data.error, "seats_full");
  const again = await activate(env, key, DEVICE_A);
  assert.equal(again.status, 200);
  assert.equal(decodeToken(again.data.token).instance, decodeToken(a.data.token).instance);
  assert.equal(env.DB.rows("SELECT * FROM activations").length, 2);
});

test("seats: 10 Macs activating one Pro key at the same moment → exactly 2 win", async () => {
  const { env } = makeEnv();
  const key = await issue(env);
  const results = await Promise.all(Array.from({ length: 10 }, (_, i) => activate(env, key, device(i + 1), `198.51.100.${i}`)));
  assert.equal(results.filter((r) => r.status === 200).length, 2);
  assert.equal(results.filter((r) => r.data.error === "seats_full").length, 8);
  assert.equal(env.DB.rows("SELECT COUNT(*) AS n FROM activations")[0].n, 2);
});

test("seats: the same Mac activating twice concurrently takes one seat", async () => {
  const { env } = makeEnv();
  const key = await issue(env);
  const [x, y] = await Promise.all([activate(env, key, DEVICE_A), activate(env, key, DEVICE_A)]);
  assert.equal(x.status, 200);
  assert.equal(y.status, 200);
  assert.equal(env.DB.rows("SELECT COUNT(*) AS n FROM activations")[0].n, 1);
  assert.equal((await activate(env, key, DEVICE_B)).status, 200);
});

test("deactivate frees the seat for another Mac", async () => {
  const { env } = makeEnv();
  const key = await issue(env);
  const a = await activate(env, key, DEVICE_A);
  await activate(env, key, DEVICE_B);
  assert.equal((await activate(env, key, DEVICE_C)).data.error, "seats_full");
  assert.deepEqual((await call(env, "/deactivate", { body: { token: a.data.token } })).data, { ok: true });
  assert.equal((await activate(env, key, DEVICE_C)).status, 200);
});

test("invalid keys, bad device ids and empty keys get coded errors", async () => {
  const { env } = makeEnv({ MAYAR_API_KEY: "" });
  assert.equal((await activate(env, "GOBLE-0000-0000-0000-0000", DEVICE_A)).data.error, "invalid_key");
  assert.equal((await activate(env, "GOBLE-UUUU", DEVICE_A)).data.error, "invalid_key");
  assert.equal((await activate(env, "some-mayar-code", DEVICE_A)).data.error, "invalid_key");
  assert.equal((await activate(env, "", DEVICE_A)).data.error, "invalid_key");
  assert.equal((await call(env, "/activate", { body: { key: "x", device: "nope" } })).data.error, "bad_request");
});

test("refresh: new token with a later exp; revoke → revoked; unrevoke → ok again", async () => {
  const { env, clock } = makeEnv();
  const key = await issue(env);
  const a = await activate(env, key, DEVICE_A);
  const before = decodeToken(a.data.token);
  clock.now += 25 * 86_400_000;
  const r = await call(env, "/refresh", { body: { token: a.data.token } });
  assert.equal(r.status, 200);
  const after = decodeToken(r.data.token);
  assert.ok(after.exp > before.exp);
  assert.equal(after.instance, before.instance);

  const admin = { Authorization: `Bearer ${env.ADMIN_TOKEN}` };
  await call(env, "/admin/revoke", { body: { key, reason: "mayar refund" }, headers: admin });
  const revoked = await call(env, "/refresh", { body: { token: r.data.token } });
  assert.equal(revoked.status, 403);
  assert.equal(revoked.data.error, "revoked");
  assert.equal((await activate(env, key, DEVICE_B)).data.error, "revoked");

  await call(env, "/admin/unrevoke", { body: { key }, headers: admin });
  assert.equal((await call(env, "/refresh", { body: { token: r.data.token } })).status, 200);
});

test("refresh: expired tokens can still renew; freed seats answer not_activated; forged tokens invalid_key", async () => {
  const { env, clock } = makeEnv();
  const key = await issue(env);
  const a = await activate(env, key, DEVICE_A);
  clock.now += 40 * 86_400_000; // past exp + grace: the server still renews if the key is good
  assert.equal((await call(env, "/refresh", { body: { token: a.data.token } })).status, 200);
  await call(env, "/deactivate", { body: { token: a.data.token } });
  const gone = await call(env, "/refresh", { body: { token: a.data.token } });
  assert.equal(gone.status, 403);
  assert.equal(gone.data.error, "not_activated");
  // A token the server can't verify is never reported as "licence gone" (the app verified it itself).
  assert.equal((await call(env, "/refresh", { body: { token: "abc.def" } })).data.error, "invalid_token");
});

test("LS key: activate takes an LS instance; same Mac reuses it; LS limit → seats_full; deactivate frees it on LS", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    const KEY = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE";
    const instances = lemonStub(fm, { keys: { [KEY]: { limit: 5, orderId: 42, variantId: 202, email: "ls@buyer.co" } } });
    const a = await activate(env, KEY, DEVICE_A);
    assert.equal(a.status, 200, JSON.stringify(a.data));
    const p = decodeToken(a.data.token);
    assert.equal(p.plan, "supporter");
    assert.equal(p.provider, "lemonsqueezy");
    assert.equal(p.email, "ls@buyer.co");
    assert.equal((await activate(env, KEY, DEVICE_A)).status, 200);
    assert.equal(instances.get(KEY).size, 1);
    for (let i = 1; i <= 4; i++) assert.equal((await activate(env, KEY, device(i))).status, 200);
    assert.equal((await activate(env, KEY, device(9))).data.error, "seats_full");
    await call(env, "/deactivate", { body: { token: a.data.token } });
    assert.equal(instances.get(KEY).size, 4);
    // Remembered from activation, so /resend can find it later.
    assert.equal(env.DB.rows("SELECT email FROM licenses WHERE key = ?1", [KEY])[0].email, "ls@buyer.co");
  } finally {
    fm.restore();
  }
});

test("LS key disabled on LS (e.g. refunded there) → revoked; LS down → upstream_error, not revoked", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    const KEY = "BBBBBBBB-BBBB-CCCC-DDDD-EEEEEEEEEEEE";
    const keys = { [KEY]: { limit: 2, orderId: 43, variantId: 201, email: "x@y.co" } };
    lemonStub(fm, { keys });
    const a = await activate(env, KEY, DEVICE_A);
    fm.on("api.lemonsqueezy.com", () => ({ status: 503, body: {} }));
    const down = await call(env, "/refresh", { body: { token: a.data.token } });
    assert.equal(down.status, 502);
    assert.equal(down.data.error, "upstream_error");
    fm.handlers.shift();
    keys[KEY].status = "disabled";
    assert.equal((await call(env, "/refresh", { body: { token: a.data.token } })).data.error, "revoked");
  } finally {
    fm.restore();
  }
});

test("Mayar-native code (legacy) activates via Mayar's verify API with seats enforced here", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    fm.on("software/v2/license/verify", (c) => {
      const b = JSON.parse(c.body);
      return b.productId === "mayar-pro" && b.licenseCode === "MYR-123" ? { body: { data: { licenseCode: { status: "ACTIVE", customer: { email: "m@y.co" } } } } } : { status: 404, body: {} };
    });
    assert.equal((await activate(env, "MYR-123", DEVICE_A)).status, 200);
    assert.equal((await activate(env, "MYR-123", DEVICE_B)).status, 200);
    assert.equal((await activate(env, "MYR-123", DEVICE_C)).data.error, "seats_full");
  } finally {
    fm.restore();
  }
});

test("signing key missing/broken → 500 server_error on /refresh and /deactivate (never invalid_key); rotated key → invalid_token", async () => {
  const { env } = makeEnv();
  const key = await issue(env);
  const a = await activate(env, key, DEVICE_A);
  for (const LICENSE_PRIVATE_KEY of ["", "not-base64-pkcs8!!"]) {
    const broken = { ...env, LICENSE_PRIVATE_KEY };
    for (const path of ["/refresh", "/deactivate"]) {
      const r = await call(broken, path, { body: { token: a.data.token } });
      assert.equal(r.status, 500, `${path} with key "${LICENSE_PRIVATE_KEY}"`);
      assert.equal(r.data.error, "server_error");
    }
  }
  const rotated = { ...env, LICENSE_PRIVATE_KEY: (await makeKeypair()).privateKey };
  const r = await call(rotated, "/refresh", { body: { token: a.data.token } });
  assert.equal(r.data.error, "invalid_token");
  assert.equal(env.DB.rows("SELECT COUNT(*) AS n FROM activations")[0].n, 1, "seat untouched");
});

test("LS 429/401/403/HTML on /refresh and /activate → upstream_error; licence and seat kept", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    const KEY = "CCCCCCCC-BBBB-CCCC-DDDD-EEEEEEEEEEEE";
    lemonStub(fm, { keys: { [KEY]: { limit: 2, orderId: 44, variantId: 201, email: "x@y.co" } } });
    const a = await activate(env, KEY, DEVICE_A);
    assert.equal(a.status, 200);
    const failures = [
      { status: 429, body: { error: "Too Many Attempts." } },
      { status: 401, body: { error: "Unauthenticated." } },
      { status: 403, body: { error: "Forbidden" } },
      new Response("<html>oops</html>", { status: 400 }),
    ];
    for (const f of failures) {
      fm.on("api.lemonsqueezy.com", () => f);
      const r = await call(env, "/refresh", { body: { token: a.data.token } });
      assert.equal(r.status, 502, JSON.stringify(r.data));
      assert.equal(r.data.error, "upstream_error");
      const act = await activate(env, KEY, DEVICE_B);
      assert.equal(act.data.error, "upstream_error");
      fm.handlers.shift();
    }
    assert.equal(env.DB.rows("SELECT status FROM licenses WHERE key = ?1", [KEY])[0].status, "active");
    assert.equal(env.DB.rows("SELECT COUNT(*) AS n FROM activations")[0].n, 1);
    assert.equal((await call(env, "/refresh", { body: { token: a.data.token } })).status, 200);
  } finally {
    fm.restore();
  }
});

test("LS: unknown key → invalid_key only on LS's explicit not-found", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    lemonStub(fm, { keys: {} });
    const r = await activate(env, "DDDDDDDD-BBBB-CCCC-DDDD-EEEEEEEEEEEE", DEVICE_A);
    assert.equal(r.data.error, "invalid_key");
  } finally {
    fm.restore();
  }
});

test("LS: the same Mac activating twice at once ends with one LS instance and one seat", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    const KEY = "EEEEEEEE-BBBB-CCCC-DDDD-EEEEEEEEEEEE";
    const instances = lemonStub(fm, { keys: { [KEY]: { limit: 2, orderId: 45, variantId: 201, email: "x@y.co" } } });
    const results = await Promise.all([activate(env, KEY, DEVICE_A), activate(env, KEY, DEVICE_A)]);
    for (const r of results) assert.equal(r.status, 200, JSON.stringify(r.data));
    const lsCalls = (a) => fm.calls.filter((c) => c.url.endsWith(`/licenses/${a}`)).length;
    assert.equal(lsCalls("activate"), 2, "both requests raced to LS");
    assert.equal(lsCalls("deactivate"), 1, "the loser gave its instance back");
    assert.equal(instances.get(KEY).size, 1);
    const [row] = env.DB.rows("SELECT instance FROM activations WHERE key = ?1", [KEY]);
    assert.ok(instances.get(KEY).has(row.instance));
    assert.deepEqual(new Set(results.map((r) => decodeToken(r.data.token).instance)), new Set([row.instance]));
    assert.equal((await activate(env, KEY, DEVICE_B)).status, 200, "second seat still free");
  } finally {
    fm.restore();
  }
});

test("LS: if recording the activation fails, the new LS instance is given back", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    const KEY = "FFFFFFFF-BBBB-CCCC-DDDD-EEEEEEEEEEEE";
    const instances = lemonStub(fm, { keys: { [KEY]: { limit: 2, orderId: 46, variantId: 201, email: "x@y.co" } } });
    const prepare = env.DB.prepare.bind(env.DB);
    env.DB.prepare = (sql) => {
      if (/INSERT OR IGNORE INTO activations/.test(sql) && /VALUES/.test(sql)) throw new Error("D1 down");
      return prepare(sql);
    };
    const r = await activate(env, KEY, DEVICE_A);
    assert.equal(r.status, 500);
    assert.equal(instances.get(KEY).size, 0);
  } finally {
    fm.restore();
  }
});
