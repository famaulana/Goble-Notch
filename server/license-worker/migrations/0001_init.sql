-- Goble Pro licence server: initial schema (Cloudflare D1 / SQLite).
-- Apply: wrangler d1 migrations apply goble-license --remote   (see docs/LICENSING.md)

-- One row per licence key, whichever store sold it.
--   provider 'goble'        our own GOBLE-XXXX-XXXX-XXXX-XXXX codes (Mayar purchases, admin-issued)
--   provider 'lemonsqueezy' Lemon Squeezy keys (UUID), recorded from webhooks or on first activation
--   provider 'mayar'        Mayar-native licence codes (legacy path, verified with Mayar's API)
-- status 'revoked' = refunded / revoked: /activate and /refresh refuse it.
CREATE TABLE licenses (
  key            TEXT PRIMARY KEY,
  provider       TEXT NOT NULL,
  plan           TEXT NOT NULL CHECK (plan IN ('pro', 'supporter')),
  seats          INTEGER NOT NULL,
  email          TEXT NOT NULL DEFAULT '',
  order_ref      TEXT,                       -- LS order id, Mayar transaction id, or admin:<id>
  status         TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'revoked')),
  revoked_at     INTEGER,
  revoke_reason  TEXT,
  email_sent_at  INTEGER,                    -- set only after Resend answered 2xx
  created_at     INTEGER NOT NULL
);
CREATE INDEX licenses_email ON licenses (email COLLATE NOCASE);
CREATE INDEX licenses_order ON licenses (provider, order_ref);
-- One code per Mayar transaction / admin issue: webhook retries can't mint a second code.
CREATE UNIQUE INDEX licenses_goble_order ON licenses (order_ref) WHERE provider = 'goble';

-- One row per Mac using a key. (key, device) is unique, so the same Mac re-activating reuses
-- its seat; the seat count is enforced inside a single INSERT … SELECT … WHERE count < seats.
CREATE TABLE activations (
  key          TEXT NOT NULL,
  device       TEXT NOT NULL,                -- hashed device id from the app (32 hex)
  device_name  TEXT NOT NULL DEFAULT '',
  instance     TEXT NOT NULL,                -- seat id in the token (LS instance id for LS keys)
  created_at   INTEGER NOT NULL,
  last_seen    INTEGER NOT NULL,
  PRIMARY KEY (key, device)
);
CREATE INDEX activations_instance ON activations (instance);

-- Lemon Squeezy orders, so refunds can find their keys (and keys created after a refund
-- arrive already revoked).
CREATE TABLE orders (
  id          TEXT PRIMARY KEY,              -- 'lemonsqueezy:<order id>'
  provider    TEXT NOT NULL,
  email       TEXT NOT NULL DEFAULT '',
  plan        TEXT,
  status      TEXT NOT NULL DEFAULT 'paid',  -- 'paid' | 'refunded'
  updated_at  INTEGER NOT NULL
);

-- Webhook events already handled (idempotency: '<source>:<event>:<id>').
CREATE TABLE webhook_events (
  id           TEXT PRIMARY KEY,
  received_at  INTEGER NOT NULL
);

-- Fixed-window counters for /activate, /resend, /reset-request, /reset. Bucket names are hashed.
CREATE TABLE rate_limits (
  bucket        TEXT PRIMARY KEY,
  window_start  INTEGER NOT NULL,
  count         INTEGER NOT NULL
);

-- One-time "free my Macs" codes, emailed to the purchase address. Only a hash is stored.
CREATE TABLE reset_codes (
  key         TEXT PRIMARY KEY,
  code_hash   TEXT NOT NULL,
  expires_at  INTEGER NOT NULL,
  attempts    INTEGER NOT NULL DEFAULT 0
);
