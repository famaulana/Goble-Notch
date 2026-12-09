import { test } from "node:test";
import assert from "node:assert/strict";
import { GOBLE_CODE, hmacSha256Hex } from "../src/util.js";
import { DEVICE_A, FetchMock, call, decodeToken, lemonStub, makeEnv, resendStub } from "./helpers.js";

function mayarStub(fm, txs) {
  fm.on("api.mayar.test/hl/v1/transactions/", (c) => {
    const id = decodeURIComponent(c.url.split("/").pop());
    const tx = txs[id];
    if (!tx) return { status: 404, body: { statusCode: 404 } };
    return { body: { statusCode: 200, data: { id, ...tx } } };
  });
}

const mayarHook = (env, id, extra = {}) =>
  call(env, `/webhook/mayar?token=${env.MAYAR_WEBHOOK_TOKEN}`, { body: { event: "payment.received", data: { id, customerEmail: "spoofed@x.co", ...extra } } });

test("Mayar: payment.received → one GOBLE code, one email (HTML + text), re-sent webhook is a no-op", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    mayarStub(fm, { tx1: { status: "SUCCESS", productId: "mayar-sup", customerEmail: "Budi@Example.com", customerName: "Budi" } });
    resendStub(fm);
    const first = await mayarHook(env, "tx1");
    assert.equal(first.status, 200);
    const second = await mayarHook(env, "tx1");
    assert.equal(second.status, 200);
    assert.equal(second.data.duplicate, true);

    const rows = env.DB.rows("SELECT * FROM licenses");
    assert.equal(rows.length, 1);
    assert.match(rows[0].key, GOBLE_CODE);
    assert.equal(rows[0].plan, "supporter");
    assert.equal(rows[0].seats, 5);
    assert.equal(rows[0].email, "budi@example.com"); // from Mayar's API, not the webhook body
    assert.ok(rows[0].email_sent_at);

    const emails = fm.emails();
    assert.equal(emails.length, 1);
    assert.deepEqual(emails[0].to, ["budi@example.com"]);
    assert.equal(emails[0].headers["Idempotency-Key"], "mayar-tx1");
    assert.ok(emails[0].html.includes(rows[0].key) && emails[0].text.includes(rows[0].key));
    assert.match(emails[0].text, /Settings → Goble Pro/);
    assert.match(emails[0].text, /5 Macs/);
    assert.match(emails[0].text, /Resend my key/);
    assert.match(emails[0].text, /Terima kasih/);
  } finally {
    fm.restore();
  }
});

test("Mayar: concurrent duplicate deliveries still create exactly one code", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    mayarStub(fm, { tx2: { status: "SUCCESS", productId: "mayar-pro", customerEmail: "a@b.co" } });
    resendStub(fm);
    const results = await Promise.all([mayarHook(env, "tx2"), mayarHook(env, "tx2"), mayarHook(env, "tx2")]);
    for (const r of results) assert.equal(r.status, 200);
    assert.equal(env.DB.rows("SELECT * FROM licenses").length, 1);
    // Every concurrent send used the same Idempotency-Key, so Resend delivers one email.
    assert.deepEqual(new Set(fm.emails().map((e) => e.headers["Idempotency-Key"])), new Set(["mayar-tx2"]));
  } finally {
    fm.restore();
  }
});

test("Mayar: email failure → 500 (Mayar retries) → retry reuses the same code and sends once", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    mayarStub(fm, { tx3: { status: "SUCCESS", productId: "mayar-pro", customerEmail: "c@d.co" } });
    resendStub(fm, 500);
    const failed = await mayarHook(env, "tx3");
    assert.equal(failed.status, 500);
    const [row] = env.DB.rows("SELECT * FROM licenses");
    assert.equal(row.email_sent_at, null);

    resendStub(fm, 200);
    const ok = await mayarHook(env, "tx3");
    assert.equal(ok.status, 200);
    const rows = env.DB.rows("SELECT * FROM licenses");
    assert.equal(rows.length, 1);
    assert.equal(rows[0].key, row.key);
    assert.ok(rows[0].email_sent_at);
    const sent = fm.emails();
    assert.equal(sent.length, 2); // one failed attempt + one delivered
    assert.ok(sent[1].text.includes(row.key));
    await mayarHook(env, "tx3");
    assert.equal(fm.emails().length, 2);
  } finally {
    fm.restore();
  }
});

test("Mayar: confirmed unpaid / other-product and non-payment events → 200 and nothing minted", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    mayarStub(fm, { unpaid: { status: "PENDING", productId: "mayar-pro", customerEmail: "a@b.co" }, other: { status: "SUCCESS", productId: "ebook", customerEmail: "a@b.co" } });
    resendStub(fm);
    assert.equal((await mayarHook(env, "unpaid")).data.ignored, "not paid");
    assert.equal((await mayarHook(env, "other")).data.ignored, "other product");
    const other = await call(env, `/webhook/mayar?token=${env.MAYAR_WEBHOOK_TOKEN}`, { body: { event: "membership.memberUnsubscribed", data: {} } });
    assert.equal(other.status, 200);
    assert.equal(env.DB.rows("SELECT * FROM licenses").length, 0);
    assert.equal(fm.emails().length, 0);
  } finally {
    fm.restore();
  }
});

test("Mayar: API down → 502 so Mayar retries; nothing stored", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    fm.on("api.mayar.test", () => ({ status: 503, body: {} }));
    const r = await mayarHook(env, "tx9");
    assert.equal(r.status, 502);
    assert.equal(env.DB.rows("SELECT * FROM licenses").length, 0);
  } finally {
    fm.restore();
  }
});

// MARK: Lemon Squeezy

async function lsHook(env, event_name, data) {
  const raw = JSON.stringify({ meta: { event_name, test_mode: true }, data });
  return call(env, "/webhook/lemonsqueezy", { raw, headers: { "X-Signature": await hmacSha256Hex(env.LS_WEBHOOK_SECRET, raw) } });
}

const LS_KEY = "11111111-2222-3333-4444-555555555555";
const order = (id, variant, extra = {}) => ({ type: "orders", id: String(id), attributes: { store_id: 111, user_email: "ls@buyer.co", status: "paid", refunded: false, first_order_item: { variant_id: variant }, ...extra } });
const keyCreated = (id, orderId, key = LS_KEY, limit = 2) => ({ type: "license-keys", id: String(id), attributes: { store_id: 111, order_id: orderId, key, user_email: "ls@buyer.co", activation_limit: limit, status: "inactive", disabled: false } });

test("LS: order_created + license_key_created store the key; duplicates are idempotent; no email by default", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    assert.equal((await lsHook(env, "license_key_created", keyCreated(9, 500, LS_KEY, 5))).status, 200); // key first…
    assert.equal((await lsHook(env, "order_created", order(500, 202))).status, 200); // …then its order
    const dup = await lsHook(env, "license_key_created", keyCreated(9, 500, LS_KEY, 5));
    assert.equal(dup.data.duplicate, true);
    const rows = env.DB.rows("SELECT * FROM licenses");
    assert.equal(rows.length, 1);
    assert.equal(rows[0].provider, "lemonsqueezy");
    assert.equal(rows[0].plan, "supporter");
    assert.equal(rows[0].order_ref, "500");
    assert.equal(rows[0].email, "ls@buyer.co");
    assert.equal(env.DB.rows("SELECT * FROM webhook_events").length, 2);
    assert.equal(fm.emails().length, 0); // LS emails the key itself
  } finally {
    fm.restore();
  }
});

test("LS: welcome email only when LS_WELCOME_EMAIL=true, once", async () => {
  const { env } = makeEnv({ LS_WELCOME_EMAIL: "true" });
  const fm = new FetchMock();
  try {
    resendStub(fm);
    await lsHook(env, "order_created", order(501, 201));
    await lsHook(env, "license_key_created", keyCreated(10, 501));
    await lsHook(env, "license_key_created", keyCreated(10, 501));
    assert.equal(fm.emails().length, 1);
    assert.match(fm.emails()[0].subject, /Welcome/);
  } finally {
    fm.restore();
  }
});

test("LS: refund → key revoked → /refresh answers revoked; /activate refuses", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    lemonStub(fm, { keys: { [LS_KEY]: { limit: 2, orderId: 600, variantId: 201, email: "ls@buyer.co" } } });
    await lsHook(env, "order_created", order(600, 201));
    await lsHook(env, "license_key_created", keyCreated(11, 600));
    const act = await call(env, "/activate", { body: { key: LS_KEY.toLowerCase(), device: DEVICE_A, deviceName: "Air" } });
    assert.equal(act.status, 200, JSON.stringify(act.data));
    assert.equal(decodeToken(act.data.token).plan, "pro");
    assert.equal((await call(env, "/refresh", { body: { token: act.data.token } })).status, 200);

    await lsHook(env, "order_refunded", order(600, 201, { status: "refunded", refunded: true }));
    const r = await call(env, "/refresh", { body: { token: act.data.token } });
    assert.equal(r.status, 403);
    assert.equal(r.data.error, "revoked");
    const again = await call(env, "/activate", { body: { key: LS_KEY, device: DEVICE_A } });
    assert.equal(again.data.error, "revoked");
  } finally {
    fm.restore();
  }
});

test("LS: partial refund keeps the licence; refund arriving before the key revokes it on arrival", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    await lsHook(env, "order_created", order(700, 201));
    await lsHook(env, "order_refunded", order(700, 201, { status: "partial_refund", refunded: false }));
    await lsHook(env, "license_key_created", keyCreated(12, 700));
    assert.equal(env.DB.rows("SELECT status FROM licenses")[0].status, "active");

    await lsHook(env, "order_refunded", order(701, 201, { status: "refunded", refunded: true }));
    await lsHook(env, "license_key_created", keyCreated(13, 701, "AAAAAAAA-2222-3333-4444-555555555555"));
    assert.equal(env.DB.rows("SELECT status FROM licenses WHERE order_ref = '701'")[0].status, "revoked");
  } finally {
    fm.restore();
  }
});

test("Mayar: unknown transaction or unreadable shape → 5xx so Mayar retries (paid buyer never dropped)", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    mayarStub(fm, {
      noStatus: { productId: "mayar-pro", customerEmail: "a@b.co" },
      noProduct: { status: "SUCCESS", customerEmail: "a@b.co" },
      noEmail: { status: "SUCCESS", productId: "mayar-pro" },
    });
    resendStub(fm);
    for (const id of ["forged-or-missing", "noStatus", "noProduct"]) {
      const r = await mayarHook(env, id);
      assert.ok(r.status >= 500, `${id} → ${r.status}`);
    }
    const noEmail = await call(env, `/webhook/mayar?token=${env.MAYAR_WEBHOOK_TOKEN}`, { body: { event: "payment.received", data: { id: "noEmail" } } });
    assert.ok(noEmail.status >= 500);
    const noId = await call(env, `/webhook/mayar?token=${env.MAYAR_WEBHOOK_TOKEN}`, { body: { event: "payment.received", data: {} } });
    assert.ok(noId.status >= 500);
    assert.equal(env.DB.rows("SELECT * FROM licenses").length, 0);
    assert.equal(fm.emails().length, 0);
  } finally {
    fm.restore();
  }
});

test("Mayar reconciliation: admin/issue with ref mayar:<tx> + a late webhook → still one key, one email", async () => {
  const { env } = makeEnv();
  const fm = new FetchMock();
  try {
    mayarStub(fm, { late1: { status: "SUCCESS", productId: "mayar-pro", customerEmail: "late@b.co" } });
    resendStub(fm);
    const admin = { Authorization: `Bearer ${env.ADMIN_TOKEN}` };
    const issued = await call(env, "/admin/issue", { body: { email: "late@b.co", plan: "pro", ref: "mayar:late1" }, headers: admin });
    assert.equal(issued.data.emailed, true);
    const again = await call(env, "/admin/issue", { body: { email: "late@b.co", plan: "pro", ref: "mayar:late1" }, headers: admin });
    assert.equal(again.data.key, issued.data.key);
    const hook = await mayarHook(env, "late1");
    assert.equal(hook.data.duplicate, true);
    assert.equal(env.DB.rows("SELECT * FROM licenses").length, 1);
    assert.equal(fm.emails().length, 1);
  } finally {
    fm.restore();
  }
});

test("mayar webhook: X-Callback-Token required when MAYAR_CALLBACK_TOKEN is set", async () => {
  const { env } = makeEnv({ MAYAR_CALLBACK_TOKEN: "cb-token-abc" });
  const url = `/webhook/mayar?token=${env.MAYAR_WEBHOOK_TOKEN}`;
  const body = { event: "testing", data: { id: "1" } };
  assert.equal((await call(env, url, { body })).status, 401);
  assert.equal((await call(env, url, { body, headers: { "X-Callback-Token": "wrong" } })).status, 401);
  const ok = await call(env, url, { body, headers: { "X-Callback-Token": "cb-token-abc" } });
  assert.equal(ok.status, 200);
  // URL token still required too.
  assert.equal((await call(env, "/webhook/mayar?token=nope", { body, headers: { "X-Callback-Token": "cb-token-abc" } })).status, 401);
});
