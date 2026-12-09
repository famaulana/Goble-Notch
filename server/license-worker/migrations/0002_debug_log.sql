-- Staging diagnostics: raw provider payloads, written only when LOG_WEBHOOK_BODIES = "true".
CREATE TABLE IF NOT EXISTS debug_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  at INTEGER NOT NULL,
  kind TEXT NOT NULL,
  body TEXT NOT NULL
);
