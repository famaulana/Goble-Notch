# Goble Pro licence server

Cloudflare Worker + D1 that sells, activates, renews and revokes Goble Pro licences without manual
work: our own `GOBLE-…` keys emailed via Resend for Creem (global) and Mayar (QRIS) purchases,
plus legacy Lemon Squeezy keys.

**Setup, API, refunds and admin commands: [docs/LICENSING.md](../../docs/LICENSING.md).**

```
src/index.js     routes: /activate /refresh /deactivate /resend /reset-request /reset /health,
                 /webhook/creem, /webhook/mayar, /webhook/lemonsqueezy, /admin/*
src/db.js        D1 queries (atomic seat claim, rate limits, idempotency)
src/stores.js    Lemon Squeezy License API, Mayar API, Creem plan mapping (parseMayarTransaction: confirm shape!)
src/email.js     Resend + email templates
src/token.js     Ed25519 tokens with exp
migrations/      D1 schema (wrangler d1 migrations apply goble-license --remote)
test/            node:test suites; real SQL on in-memory SQLite (sql.js), mocked outbound fetch
```

```sh
npm ci
npm test          # Node 20+; wrangler itself needs Node 22+
```
