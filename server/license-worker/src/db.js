// D1 queries. Every write that matters for correctness is a single statement (D1 runs each
// statement atomically), so concurrent requests can't over-fill seats or mint duplicate codes.

import { sha256Hex } from "./util.js";

export const getLicense = (env, key) => env.DB.prepare("SELECT * FROM licenses WHERE key = ?1").bind(key).first();

export const licensesByEmail = (env, email) =>
  env.DB.prepare("SELECT * FROM licenses WHERE email = ?1 COLLATE NOCASE AND status = 'active' ORDER BY created_at")
    .bind(email)
    .all()
    .then((r) => r.results || []);

/** Inserts a licence row, or refreshes plan/email/seats on an existing one (never un-revokes). */
export function upsertLicense(env, { key, provider, plan, seats, email, orderRef, status = "active" }, now) {
  return env.DB.prepare(
    `INSERT INTO licenses (key, provider, plan, seats, email, order_ref, status, revoked_at, created_at)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, CASE WHEN ?7 = 'revoked' THEN ?8 END, ?8)
     ON CONFLICT(key) DO UPDATE SET
       plan = excluded.plan,
       seats = excluded.seats,
       email = CASE WHEN excluded.email <> '' THEN excluded.email ELSE licenses.email END,
       order_ref = COALESCE(excluded.order_ref, licenses.order_ref),
       status = CASE WHEN excluded.status = 'revoked' THEN 'revoked' ELSE licenses.status END,
       revoked_at = CASE WHEN excluded.status = 'revoked' AND licenses.status <> 'revoked' THEN ?8 ELSE licenses.revoked_at END`,
  )
    .bind(key, provider, plan, seats, email || "", orderRef ?? null, status, now)
    .run();
}

export function setRevoked(env, key, revoked, reason, now) {
  return env.DB.prepare(
    `UPDATE licenses SET status = ?2, revoked_at = CASE WHEN ?2 = 'revoked' THEN ?4 END,
       revoke_reason = CASE WHEN ?2 = 'revoked' THEN ?3 END WHERE key = ?1`,
  )
    .bind(key, revoked ? "revoked" : "active", reason ?? null, now)
    .run();
}

// MARK: Activations / seats

export const activationsFor = (env, key) =>
  env.DB.prepare("SELECT device, device_name, instance, created_at, last_seen FROM activations WHERE key = ?1 ORDER BY created_at")
    .bind(key)
    .all()
    .then((r) => r.results || []);

export const activation = (env, key, device) =>
  env.DB.prepare("SELECT * FROM activations WHERE key = ?1 AND device = ?2").bind(key, device).first();

export const activationByInstance = (env, instance, device) =>
  env.DB.prepare("SELECT * FROM activations WHERE instance = ?1 AND device = ?2").bind(instance, device).first();

/**
 * Takes a seat for (key, device) if one is free, in ONE statement: the count and the insert
 * can't be split by a concurrent request. A Mac that already has a seat keeps it (OR IGNORE).
 * Returns the activation row, or null when every seat is taken by other Macs.
 */
export async function claimSeat(env, { key, device, deviceName, instance, seats }, now) {
  await env.DB.prepare(
    `INSERT OR IGNORE INTO activations (key, device, device_name, instance, created_at, last_seen)
     SELECT ?1, ?2, ?3, ?4, ?5, ?5
     WHERE (SELECT COUNT(*) FROM activations WHERE key = ?1 AND device <> ?2) < ?6`,
  )
    .bind(key, device, deviceName, instance, now, seats)
    .run();
  const row = await activation(env, key, device);
  if (row) await touch(env, key, device, deviceName, now);
  return row;
}

/**
 * Records an activation Lemon Squeezy already allowed (LS enforces its own limit). The first
 * writer for (key, device) wins; returns the row so a concurrent loser can free its own LS instance.
 */
export async function putLemonActivation(env, { key, device, deviceName, instance }, now) {
  await env.DB.prepare(
    `INSERT OR IGNORE INTO activations (key, device, device_name, instance, created_at, last_seen) VALUES (?1, ?2, ?3, ?4, ?5, ?5)`,
  )
    .bind(key, device, deviceName, instance, now)
    .run();
  return activation(env, key, device);
}

export function touch(env, key, device, deviceName, now) {
  return env.DB.prepare(
    "UPDATE activations SET last_seen = ?3, device_name = CASE WHEN ?4 IS NOT NULL AND ?4 <> '' THEN ?4 ELSE device_name END WHERE key = ?1 AND device = ?2",
  )
    .bind(key, device, now, deviceName ?? null)
    .run();
}

export const deleteActivation = (env, key, device) =>
  env.DB.prepare("DELETE FROM activations WHERE key = ?1 AND device = ?2").bind(key, device).run();

export const deleteActivations = (env, key) => env.DB.prepare("DELETE FROM activations WHERE key = ?1").bind(key).run();

// MARK: Orders (Lemon Squeezy)

export function upsertOrder(env, { id, provider, email, plan, status }, now) {
  return env.DB.prepare(
    `INSERT INTO orders (id, provider, email, plan, status, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
     ON CONFLICT(id) DO UPDATE SET
       email = CASE WHEN excluded.email <> '' THEN excluded.email ELSE orders.email END,
       plan = COALESCE(excluded.plan, orders.plan),
       status = CASE WHEN orders.status = 'refunded' THEN 'refunded' ELSE excluded.status END,
       updated_at = excluded.updated_at`,
  )
    .bind(id, provider, email || "", plan ?? null, status, now)
    .run();
}

export const getOrder = (env, id) => env.DB.prepare("SELECT * FROM orders WHERE id = ?1").bind(id).first();

// MARK: Webhook idempotency

export const eventSeen = async (env, id) => !!(await env.DB.prepare("SELECT 1 AS x FROM webhook_events WHERE id = ?1").bind(id).first());

export const markEvent = (env, id, now) =>
  env.DB.prepare("INSERT OR IGNORE INTO webhook_events (id, received_at) VALUES (?1, ?2)").bind(id, now).run();

// MARK: Rate limiting (fixed window, one atomic upsert per hit)

/**
 * Counts a hit in `bucket` (e.g. "activate:ip:1.2.3.4") and returns true while the count is
 * within `limit` for the current window. Bucket names are hashed so raw IPs/emails aren't stored.
 */
export async function hit(env, bucket, limit, windowSeconds, now) {
  const windowStart = now - (now % windowSeconds);
  const id = await sha256Hex(`rl:${bucket}`);
  const row = await env.DB.prepare(
    `INSERT INTO rate_limits (bucket, window_start, count) VALUES (?1, ?2, 1)
     ON CONFLICT(bucket) DO UPDATE SET
       count = CASE WHEN rate_limits.window_start = excluded.window_start THEN rate_limits.count + 1 ELSE 1 END,
       window_start = excluded.window_start
     RETURNING count`,
  )
    .bind(id, windowStart)
    .first();
  return Number(row?.count ?? 1) <= limit;
}

export const pruneRateLimits = (env, now) =>
  env.DB.prepare("DELETE FROM rate_limits WHERE window_start < ?1").bind(now - 86_400).run();

// MARK: Reset codes

export function putResetCode(env, key, codeHash, expiresAt) {
  return env.DB.prepare(
    `INSERT INTO reset_codes (key, code_hash, expires_at, attempts) VALUES (?1, ?2, ?3, 0)
     ON CONFLICT(key) DO UPDATE SET code_hash = excluded.code_hash, expires_at = excluded.expires_at, attempts = 0`,
  )
    .bind(key, codeHash, expiresAt)
    .run();
}

/**
 * Uses up one attempt atomically and returns the stored hash, or null when the code is missing,
 * expired or out of attempts. Concurrent guesses can't exceed `maxAttempts`.
 */
export const takeResetAttempt = (env, key, now, maxAttempts) =>
  env.DB.prepare(
    "UPDATE reset_codes SET attempts = attempts + 1 WHERE key = ?1 AND attempts < ?3 AND expires_at >= ?2 RETURNING code_hash",
  )
    .bind(key, now, maxAttempts)
    .first();

export const deleteResetCode = (env, key) => env.DB.prepare("DELETE FROM reset_codes WHERE key = ?1").bind(key).run();
