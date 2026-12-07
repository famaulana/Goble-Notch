import { test } from "node:test";
import assert from "node:assert/strict";
import { GOBLE_CODE, hmacSha256Hex } from "../src/util.js";
import { DEVICE_A, FetchMock, call, decodeToken, makeEnv, resendStub } from "./helpers.js";

const CREEM = { CREEM_WEBHOOK_SECRET: "whsec_creem_test", CREEM_PRO_PRODUCT_ID: "prod_pro", CREEM_SUPPORTER_PRODUCT_ID: "prod_sup" };
const creemEnv = (o = {}) => makeEnv({ ...CREEM, ...o });

async function creemHook(env, body, { signature } = {}) {
  const raw = JSON.stringify(body);
  const sig = signature === undefined ? await hmacSha256Hex(env.CREEM_WEBHOOK_SECRET, raw) : signature;
  return call(env, "/webhook/creem", { raw, headers: sig === null ? {} : { "creem-signature": sig } });
}

let n = 0;
const evt = (eventType, object, id = `evt_${++n}`) => ({ id, eventType, created_at: 1764547200000, object });

const checkout = (orderId, { product = "prod_pro", status = "paid", email = "Buyer@Example.com", units = 1, extra = {}, order = {} } = {}) =>
  evt("checkout.completed", {
    id: `ch_${orderId}`,
    object: "checkout",
    status: "completed",
    mode: "test",
    units,
    order: { id: orderId, product, amount: 900, currency: "USD", amount_paid: 900, status, type: "onetime", transaction: `tran_${orderId}`, mode: "test", ...order },
    product: { id: product, name: "Goble Pro" },
    customer: { id: "cust_1", email, name: "Buyer", country: "US" },
    license_keys: [{ id: "lk_1", key: "CREEM-OWN-KEY" }],
    ...extra,
  });

const refund = (orderId, refunded, paid = 900) =>
  evt("refund.created", {
    id: `ref_${orderId}_${refunded}`,
    status: "succeeded",
    refund_amount: refunded,
    refund_currency: "USD",
    transaction: { id: `tran_${orderId}`, amount_paid: paid, refunded_amount: refunded, status: refunded >= paid ? "refunded" : "partially_refunded", order: orderId },
    order: { id: orderId, product: "prod_pro", amount_paid: paid },
    checkout: { id: `ch_${orderId}` },
    customer: { email: "buyer@example.com" },
  });

const licenses = (env) => env.DB.rows("SELECT * FROM licenses");

test("Creem: signed checkout.completed → one GOBLE code + one email; Creem's own keys ignored", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    const r = await creemHook(env, checkout("ord_1", { product: "prod_sup" }));
    assert.equal(r.status, 200, JSON.stringify(r.data));
    const rows = licenses(env);
    assert.equal(rows.length, 1);
    assert.match(rows[0].key, GOBLE_CODE);
    assert.equal(rows[0].provider, "goble");
    assert.equal(rows[0].order_ref, "creem:ord_1");
    assert.equal(rows[0].plan, "supporter");
    assert.equal(rows[0].seats, 5);
    assert.equal(rows[0].email, "buyer@example.com");
    assert.ok(rows[0].email_sent_at);
    const emails = fm.emails();
    assert.equal(emails.length, 1);
    assert.deepEqual(emails[0].to, ["buyer@example.com"]);
    assert.equal(emails[0].headers["Idempotency-Key"], "creem-ord_1");
    assert.ok(emails[0].text.includes(rows[0].key));
    assert.ok(!emails[0].text.includes("CREEM-OWN-KEY"));

    // The code activates like any GOBLE code.
    const act = await call(env, "/activate", { body: { key: rows[0].key, device: DEVICE_A, deviceName: "Air" } });
    assert.equal(act.status, 200);
    assert.equal(decodeToken(act.data.token).plan, "supporter");
  } finally {
    fm.restore();
  }
});

test("Creem: missing or wrong signature → 401, nothing stored; no secret configured → 404", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    assert.equal((await creemHook(env, checkout("ord_x"), { signature: null })).status, 401);
    assert.equal((await creemHook(env, checkout("ord_x"), { signature: "deadbeef" })).status, 401);
    const other = await hmacSha256Hex("some-other-secret", JSON.stringify(checkout("ord_x")));
    assert.equal((await creemHook(env, checkout("ord_x"), { signature: other })).status, 401);
    assert.equal(licenses(env).length, 0);
    assert.equal(fm.emails().length, 0);

    const { env: off } = makeEnv();
    const r = await call(off, "/webhook/creem", { raw: "{}", headers: { "creem-signature": "x" } });
    assert.equal(r.status, 404);
  } finally {
    fm.restore();
  }
});

test("Creem: same event twice and a manual resend (new event id) → still one code, one email", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    const e = checkout("ord_2");
    assert.equal((await creemHook(env, e)).status, 200);
    const again = await creemHook(env, e);
    assert.equal(again.data.duplicate, true);
    const resent = await creemHook(env, { ...e, id: "evt_manual_resend" });
    assert.equal(resent.status, 200);
    assert.equal(resent.data.duplicate, true);
    assert.equal(licenses(env).length, 1);
    assert.equal(fm.emails().length, 1);
  } finally {
    fm.restore();
  }
});

test("Creem: concurrent deliveries mint exactly one code", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    const e = checkout("ord_c");
    const rs = await Promise.all([creemHook(env, e), creemHook(env, { ...e, id: "evt_other" }), creemHook(env, e)]);
    for (const r of rs) assert.equal(r.status, 200);
    assert.equal(licenses(env).length, 1);
    assert.deepEqual(new Set(fm.emails().map((m) => m.headers["Idempotency-Key"])), new Set(["creem-ord_c"]));
  } finally {
    fm.restore();
  }
});

test("Creem: email failure → 500 (Creem retries) → retry reuses the code and sends once", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm, 500);
    const e = checkout("ord_3");
    const failed = await creemHook(env, e);
    assert.equal(failed.status, 500);
    const [row] = licenses(env);
    assert.equal(row.email_sent_at, null);

    resendStub(fm, 200);
    assert.equal((await creemHook(env, e)).status, 200); // automatic retry: same event id
    const rows = licenses(env);
    assert.equal(rows.length, 1);
    assert.equal(rows[0].key, row.key);
    assert.ok(rows[0].email_sent_at);
    assert.equal(fm.emails().length, 2); // one failed + one delivered
    await creemHook(env, e);
    assert.equal(fm.emails().length, 2);
  } finally {
    fm.restore();
  }
});

test("Creem: missing customer email → 5xx so Creem retries; nothing minted", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    const r = await creemHook(env, checkout("ord_ne", { email: "" }));
    assert.ok(r.status >= 500);
    assert.equal(licenses(env).length, 0);
  } finally {
    fm.restore();
  }
});

test("Creem: unknown product, unpaid order and other events → 200 and nothing minted", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    const other = await creemHook(env, checkout("ord_4", { product: "prod_ebook" }));
    assert.equal(other.status, 200);
    assert.equal(other.data.ignored, "other product");
    const unpaid = await creemHook(env, checkout("ord_5", { status: "pending" }));
    assert.equal(unpaid.status, 200);
    assert.equal(unpaid.data.ignored, "not paid");
    const sub = await creemHook(env, evt("subscription.active", { id: "sub_1" }));
    assert.equal(sub.status, 200);
    assert.equal(licenses(env).length, 0);
    assert.equal(fm.emails().length, 0);
  } finally {
    fm.restore();
  }
});

test("Creem: order with discount code GOBLEPRO still mints Pro", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    const e = checkout("ord_6", { extra: { discount: { id: "dis_1", discountCode: "GOBLEPRO", type: "fixed" } }, order: { amount: 1500, discount_amount: 600, amount_paid: 900 } });
    assert.equal((await creemHook(env, e)).status, 200);
    const [row] = licenses(env);
    assert.equal(row.plan, "pro");
    assert.equal(row.seats, 2);
    assert.equal(fm.emails().length, 1);
  } finally {
    fm.restore();
  }
});

test("Creem: full refund revokes → /refresh answers revoked; partial refund keeps", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    await creemHook(env, checkout("ord_7"));
    await creemHook(env, checkout("ord_8"));
    const key7 = env.DB.rows("SELECT key FROM licenses WHERE order_ref = 'creem:ord_7'")[0].key;
    const act = await call(env, "/activate", { body: { key: key7, device: DEVICE_A, deviceName: "Air" } });
    assert.equal(act.status, 200);
    assert.equal((await call(env, "/refresh", { body: { token: act.data.token } })).status, 200);

    assert.equal((await creemHook(env, refund("ord_8", 300))).status, 200);
    assert.equal(env.DB.rows("SELECT status FROM licenses WHERE order_ref = 'creem:ord_8'")[0].status, "active");

    assert.equal((await creemHook(env, refund("ord_7", 900))).status, 200);
    const [row] = env.DB.rows("SELECT * FROM licenses WHERE order_ref = 'creem:ord_7'");
    assert.equal(row.status, "revoked");
    assert.equal(row.revoke_reason, "creem refund");
    const r = await call(env, "/refresh", { body: { token: act.data.token } });
    assert.equal(r.status, 403);
    assert.equal(r.data.error, "revoked");
    assert.equal(env.DB.rows("SELECT status FROM licenses WHERE order_ref = 'creem:ord_8'")[0].status, "active");
  } finally {
    fm.restore();
  }
});

test("Creem: refund before checkout.completed → licence created revoked, no email", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    assert.equal((await creemHook(env, refund("ord_9", 900))).status, 200);
    const r = await creemHook(env, checkout("ord_9"));
    assert.equal(r.status, 200);
    assert.equal(r.data.ignored, "revoked");
    const [row] = licenses(env);
    assert.equal(row.status, "revoked");
    assert.equal(row.revoke_reason, "creem refund");
    assert.equal(fm.emails().length, 0);
  } finally {
    fm.restore();
  }
});

test("Creem: dispute revokes the licence", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    await creemHook(env, checkout("ord_10"));
    const d = await creemHook(env, evt("dispute.created", { id: "disp_1", amount: 900, currency: "USD", transaction: { id: "tran_ord_10", order: "ord_10" } }));
    assert.equal(d.status, 200);
    const [row] = licenses(env);
    assert.equal(row.status, "revoked");
    assert.equal(row.revoke_reason, "creem dispute");
  } finally {
    fm.restore();
  }
});

test("Creem: buyer charged in IDR — full refund in USD or IDR revokes, partial keeps", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    // Shape seen in test mode for an Indonesian buyer: list price USD, amount_paid in IDR minor units.
    const idrOrder = { amount: 1200, currency: "USD", amount_paid: 22529193 };
    for (const id of ["ord_idr1", "ord_idr2", "ord_idr3", "ord_idr4"]) await creemHook(env, checkout(id, { order: idrOrder }));
    const refundEvt = (orderId, refund_amount, refund_currency, txExtra = {}) =>
      evt("refund.created", {
        id: `ref_${orderId}`,
        status: "succeeded",
        refund_amount,
        refund_currency,
        transaction: { id: `tran_${orderId}`, amount: 1200, amount_paid: 22529193, currency: "USD", status: "paid", order: orderId, ...txExtra },
        order: { id: orderId, product: "prod_pro", ...idrOrder },
      });
    const status = (id) => env.DB.rows(`SELECT status FROM licenses WHERE order_ref = 'creem:${id}'`)[0].status;
    await creemHook(env, refundEvt("ord_idr1", 1200, "USD")); // full, reported in USD
    await creemHook(env, refundEvt("ord_idr2", 22529193, "IDR")); // full, reported in IDR
    await creemHook(env, refundEvt("ord_idr3", 400, "USD")); // partial
    await creemHook(env, refundEvt("ord_idr4", 1, "USD", { status: "refunded" })); // Creem says fully refunded
    assert.equal(status("ord_idr1"), "revoked");
    assert.equal(status("ord_idr2"), "revoked");
    assert.equal(status("ord_idr3"), "active");
    assert.equal(status("ord_idr4"), "revoked");
  } finally {
    fm.restore();
  }
});

test("Creem: full refund of a GOBLEPRO-discounted order revokes", async () => {
  const { env } = creemEnv();
  const fm = new FetchMock();
  try {
    resendStub(fm);
    await creemHook(env, checkout("ord_disc", { order: { amount: 1200, discount_amount: 300, amount_paid: 900, currency: "USD" } }));
    await creemHook(
      env,
      evt("refund.created", {
        id: "ref_disc",
        status: "succeeded",
        refund_amount: 900,
        refund_currency: "USD",
        transaction: { id: "tran_disc", amount_paid: 900, status: "paid", order: "ord_disc" },
        order: { id: "ord_disc", product: "prod_pro", amount: 1200, discount_amount: 300, amount_paid: 900, currency: "USD" },
      }),
    );
    assert.equal(env.DB.rows("SELECT status FROM licenses WHERE order_ref = 'creem:ord_disc'")[0].status, "revoked");
  } finally {
    fm.restore();
  }
});
