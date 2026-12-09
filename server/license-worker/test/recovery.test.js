import { test } from "node:test";
import assert from "node:assert/strict";
import { DEVICE_A, DEVICE_B, DEVICE_C, FetchMock, call, makeEnv, resendStub } from "./helpers.js";

const admin = (env) => ({ Authorization: `Bearer ${env.ADMIN_TOKEN}` });

async function withMock(fn) {
  const fm = new FetchMock();
  try {
    resendStub(fm);
    await fn(fm);
  } finally {
    fm.restore();
  }
}

test("resend: same reply for a buyer and a stranger; only the buyer gets an email with all keys", () =>
  withMock(async (fm) => {
    const { env } = makeEnv();
    const k1 = (await call(env, "/admin/issue", { body: { email: "buyer@example.com", plan: "pro", sendEmail: false }, headers: admin(env) })).data.key;
    const k2 = (await call(env, "/admin/issue", { body: { email: "buyer@example.com", plan: "supporter", sendEmail: false }, headers: admin(env) })).data.key;

    const buyer = await call(env, "/resend", { body: { email: "  Buyer@Example.com " }, ip: "192.0.2.1" });
    const stranger = await call(env, "/resend", { body: { email: "nobody@example.com" }, ip: "192.0.2.2" });
    assert.equal(buyer.status, 200);
    assert.deepEqual(buyer, stranger);

    const emails = fm.emails();
    assert.equal(emails.length, 1);
    assert.deepEqual(emails[0].to, ["buyer@example.com"]);
    assert.ok(emails[0].text.includes(k1) && emails[0].text.includes(k2));
  }));

test("resend: revoked keys aren't re-sent; bad email is a 400", () =>
  withMock(async (fm) => {
    const { env } = makeEnv();
    const k = (await call(env, "/admin/issue", { body: { email: "r@example.com", sendEmail: false }, headers: admin(env) })).data.key;
    await call(env, "/admin/revoke", { body: { key: k }, headers: admin(env) });
    assert.equal((await call(env, "/resend", { body: { email: "r@example.com" } })).status, 200);
    assert.equal(fm.emails().length, 0);
    assert.equal((await call(env, "/resend", { body: { email: "not-an-email" } })).data.error, "bad_request");
  }));

test("rate limit: /resend per email and per IP, window resets after an hour", () =>
  withMock(async () => {
    const { env, clock } = makeEnv();
    const send = (email, ip) => call(env, "/resend", { body: { email }, ip });
    for (let i = 0; i < 3; i++) assert.equal((await send("same@example.com", `10.0.0.${i}`)).status, 200);
    const limited = await send("same@example.com", "10.0.0.99");
    assert.equal(limited.status, 429);
    assert.equal(limited.data.error, "rate_limited");

    for (let i = 0; i < 5; i++) assert.equal((await send(`u${i}@example.com`, "10.9.9.9")).status, 200);
    assert.equal((await send("u9@example.com", "10.9.9.9")).status, 429);

    clock.now += 3_600_000;
    assert.equal((await send("same@example.com", "10.0.0.50")).status, 200);
    // Buckets are hashed: no raw emails or IPs in the table.
    const buckets = env.DB.rows("SELECT bucket FROM rate_limits").map((r) => r.bucket).join(" ");
    assert.doesNotMatch(buckets, /example\.com|10\.9/);
  }));

test("rate limit: /activate per key", async () => {
  const { env } = makeEnv({ MAYAR_API_KEY: "" });
  let last;
  for (let i = 0; i < 11; i++) last = await call(env, "/activate", { body: { key: "GOBLE-AAAA-AAAA-AAAA-AAAA", device: DEVICE_A }, ip: `10.1.1.${i}` });
  assert.equal(last.status, 429);
});

test("free my Macs: reset-request emails a code to the buyer; wrong code fails; right code frees every seat", () =>
  withMock(async (fm) => {
    const { env } = makeEnv();
    const key = (await call(env, "/admin/issue", { body: { email: "owner@example.com", sendEmail: false }, headers: admin(env) })).data.key;
    for (const d of [DEVICE_A, DEVICE_B]) assert.equal((await call(env, "/activate", { body: { key, device: d } })).status, 200);
    assert.equal((await call(env, "/activate", { body: { key, device: DEVICE_C } })).data.error, "seats_full");

    const reqd = await call(env, "/reset-request", { body: { key: key.toLowerCase() } });
    const unknown = await call(env, "/reset-request", { body: { key: "GOBLE-ZZZZ-ZZZZ-ZZZZ-ZZZZ" } });
    assert.deepEqual(reqd, unknown); // no hint whether the key exists
    const mails = fm.emails();
    assert.equal(mails.length, 1);
    assert.deepEqual(mails[0].to, ["owner@example.com"]);
    const code = mails[0].text.match(/Reset code: ([0-9A-Z]{4}-[0-9A-Z]{4})/)[1];
    assert.ok(!mails[0].text.includes(key), "reset email must not contain the full key");

    assert.equal((await call(env, "/reset", { body: { key, code: "0000-0000" } })).data.error, "invalid_code");
    const ok = await call(env, "/reset", { body: { key, code: code.toLowerCase() } });
    assert.equal(ok.status, 200, JSON.stringify(ok.data));
    assert.equal(ok.data.freed, 2);
    assert.equal((await call(env, "/activate", { body: { key, device: DEVICE_C } })).status, 200);
    // One-time: the same code doesn't work twice.
    assert.equal((await call(env, "/reset", { body: { key, code } })).data.error, "invalid_code");
  }));

test("free my Macs: codes expire and lock after 5 wrong tries", () =>
  withMock(async (fm) => {
    const { env, clock } = makeEnv();
    const key = (await call(env, "/admin/issue", { body: { email: "o@example.com", sendEmail: false }, headers: admin(env) })).data.key;
    await call(env, "/reset-request", { body: { key } });
    const code = fm.emails()[0].text.match(/Reset code: (\S+)/)[1];
    for (let i = 0; i < 5; i++) await call(env, "/reset", { body: { key, code: "WRNG-CODE" } });
    assert.equal((await call(env, "/reset", { body: { key, code } })).data.error, "invalid_code");

    await call(env, "/reset-request", { body: { key } });
    const code2 = fm.emails()[1].text.match(/Reset code: (\S+)/)[1];
    clock.now += 31 * 60_000;
    assert.equal((await call(env, "/reset", { body: { key, code: code2 } })).data.error, "invalid_code");
  }));

test("admin: wrong/missing token is 401, unset ADMIN_TOKEN hides the routes, lookup lists activations", () =>
  withMock(async () => {
    const { env } = makeEnv();
    assert.equal((await call(env, "/admin/issue", { body: { email: "a@b.co" } })).status, 401);
    assert.equal((await call(env, "/admin/issue", { body: { email: "a@b.co" }, headers: { Authorization: "Bearer wrong" } })).status, 401);
    const { env: noAdmin } = makeEnv({ ADMIN_TOKEN: "" });
    assert.equal((await call(noAdmin, "/admin/issue", { body: { email: "a@b.co" }, headers: { Authorization: "Bearer " } })).status, 404);

    const issued = await call(env, "/admin/issue", { body: { email: "a@b.co", plan: "supporter" }, headers: admin(env) });
    assert.equal(issued.data.emailed, true);
    await call(env, "/activate", { body: { key: issued.data.key, device: DEVICE_A, deviceName: "Studio" } });
    const look = await call(env, `/admin/license?key=${issued.data.key}`, { method: "GET", headers: admin(env) });
    assert.equal(look.data.license.plan, "supporter");
    assert.equal(look.data.activations.length, 1);
    assert.equal(look.data.activations[0].device_name, "Studio");
    const byEmail = await call(env, "/admin/license?email=A@B.co", { method: "GET", headers: admin(env) });
    assert.equal(byEmail.data.licenses.length, 1);
    const freed = await call(env, "/admin/free", { body: { key: issued.data.key }, headers: admin(env) });
    assert.equal(freed.data.freed, 1);
  }));

test("free my Macs: concurrent wrong guesses can't exceed the 5-attempt limit", () =>
  withMock(async (fm) => {
    const { env } = makeEnv();
    const key = (await call(env, "/admin/issue", { body: { email: "o@example.com", sendEmail: false }, headers: admin(env) })).data.key;
    await call(env, "/reset-request", { body: { key } });
    const code = fm.emails()[0].text.match(/Reset code: (\S+)/)[1];
    await Promise.all(Array.from({ length: 8 }, (_, i) => call(env, "/reset", { body: { key, code: "WRNG-CODE" }, ip: `10.2.0.${i}` })));
    assert.equal(env.DB.rows("SELECT attempts FROM reset_codes")[0].attempts, 5);
    assert.equal((await call(env, "/reset", { body: { key, code } })).data.error, "invalid_code");
  }));

test("rate limit behind the VPS proxy: real IP trusted only with the proxy secret", () =>
  withMock(async () => {
    const { env } = makeEnv({ PROXY_SECRET: "proxy-secret-123" });
    const VPS = "187.77.117.222";
    const viaProxy = (email, realIP, secret = "proxy-secret-123") =>
      call(env, "/resend", { body: { email }, ip: VPS, headers: { "X-Goble-Proxy": secret, "X-Goble-Client-IP": realIP } });
    // Different buyers behind the same proxy get their own per-IP limit (5/h).
    for (let i = 0; i < 8; i++) assert.equal((await viaProxy(`p${i}@example.com`, `198.51.100.${i}`)).status, 200);
    // One buyer still hits the per-IP limit.
    for (let i = 0; i < 5; i++) await viaProxy(`q${i}@example.com`, "198.51.100.200");
    assert.equal((await viaProxy("q9@example.com", "198.51.100.200")).status, 429);
    // A wrong secret means the header is ignored: all such calls count against the caller's own IP.
    const { env: env2 } = makeEnv({ PROXY_SECRET: "proxy-secret-123" });
    const spoof = (email, fake) =>
      call(env2, "/resend", { body: { email }, ip: "203.0.113.50", headers: { "X-Goble-Proxy": "wrong", "X-Goble-Client-IP": fake } });
    for (let i = 0; i < 5; i++) assert.equal((await spoof(`s${i}@example.com`, `192.0.2.${i}`)).status, 200);
    assert.equal((await spoof("s9@example.com", "192.0.2.99")).status, 429);
  }));
