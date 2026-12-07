// Emails via Resend's HTTP API (https://resend.com/docs/api-reference/emails/send-email).
// Sender: EMAIL_FROM (e.g. "Goble Notch <pro@famaulana.com>"). Reply-To: SUPPORT_EMAIL.

import { SEATS } from "./util.js";

/** Sends one email. Resolves true only on a 2xx from Resend. Never throws. */
export async function sendEmail(env, { to, subject, html, text, idempotencyKey }) {
  if (!env.RESEND_API_KEY || !env.EMAIL_FROM) {
    console.error("email: RESEND_API_KEY or EMAIL_FROM not set");
    return false;
  }
  const headers = { Authorization: `Bearer ${env.RESEND_API_KEY}`, "Content-Type": "application/json" };
  // Resend drops a repeat with the same key (24 h), so a webhook retry can't send twice.
  if (idempotencyKey) headers["Idempotency-Key"] = String(idempotencyKey).slice(0, 256);
  const body = { from: env.EMAIL_FROM, to: [to], subject, html, text };
  if (env.SUPPORT_EMAIL) body.reply_to = env.SUPPORT_EMAIL;
  try {
    const res = await fetch("https://api.resend.com/emails", { method: "POST", headers, body: JSON.stringify(body) });
    if (!res.ok) console.error(`email: Resend HTTP ${res.status} ${await res.text().catch(() => "")}`);
    return res.ok;
  } catch (e) {
    console.error(`email: ${e.message}`);
    return false;
  }
}

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const app = (env) => env.APP_NAME || "Goble Notch";
const planTitle = (plan) => (plan === "supporter" ? "Supporter" : "Pro");

function layout(env, inner) {
  return `<!doctype html><html><body style="margin:0;padding:24px;background:#f5f3ef;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;color:#1d1d1f">
<div style="max-width:520px;margin:0 auto;background:#fff;border-radius:14px;padding:28px">${inner}
<p style="color:#86868b;font-size:12px;margin-top:28px">${esc(app(env))}${env.SUPPORT_EMAIL ? ` · Questions? Reply to this email or write to ${esc(env.SUPPORT_EMAIL)}` : ""}</p>
</div></body></html>`;
}

const codeBox = (key) =>
  `<p style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:18px;letter-spacing:1px;background:#fff7e0;border:1px solid #f0d58a;border-radius:10px;padding:14px;text-align:center;user-select:all">${esc(key)}</p>`;

/** The licence email for our own GOBLE codes (Mayar purchases, admin-issued keys). */
export function licenseEmail(env, { key, plan }) {
  const seats = SEATS[plan] || SEATS.pro;
  const title = `${app(env)} ${planTitle(plan)}`;
  const subject = `Your ${title} licence key`;
  const text = `Thanks for buying ${title}!

Your licence key:

    ${key}

How to activate:
  1. Open ${app(env)} → Settings → Goble Pro.
  2. Paste the key and click Activate.

This key works on ${seats} Macs. To move it, use "Move to another Mac" in Settings → Goble Pro,
or "Free my Macs" if a Mac is lost.
Lost this email? In Settings → Goble Pro, use "Resend my key" with this email address.

Terima kasih! Tempel kode di atas di Settings → Goble Pro untuk mengaktifkan.
`;
  const html = layout(
    env,
    `<h2 style="margin-top:0">Thanks for buying ${esc(title)}!</h2>
<p>Your licence key:</p>${codeBox(key)}
<p><b>How to activate</b></p>
<ol><li>Open ${esc(app(env))} → <b>Settings → Goble Pro</b>.</li><li>Paste the key and click <b>Activate</b>.</li></ol>
<p>This key works on <b>${seats} Macs</b>. To move it, use “Move to another Mac” in Settings → Goble Pro, or “Free my Macs” if a Mac is lost.</p>
<p>Lost this email? In Settings → Goble Pro, use <b>“Resend my key”</b> with this email address.</p>
<p style="color:#555">🇮🇩 Terima kasih! Tempel kode di atas di <b>Settings → Goble Pro</b> untuk mengaktifkan.</p>`,
  );
  return { subject, html, text };
}

/** Welcome / instructions email for Lemon Squeezy buyers (LS already sends the key). Off by default. */
export function welcomeEmail(env, { plan }) {
  const title = `${app(env)} ${planTitle(plan)}`;
  const subject = `Welcome to ${title}`;
  const text = `Thanks for buying ${title}! Lemon Squeezy emailed your licence key separately.

Open ${app(env)} → Settings → Goble Pro, paste the key and click Activate. It works on ${SEATS[plan] || 2} Macs.
`;
  const html = layout(
    env,
    `<h2 style="margin-top:0">Thanks for buying ${esc(title)}!</h2>
<p>Lemon Squeezy emailed your licence key separately.</p>
<p>Open ${esc(app(env))} → <b>Settings → Goble Pro</b>, paste the key and click <b>Activate</b>. It works on ${SEATS[plan] || 2} Macs.</p>`,
  );
  return { subject, html, text };
}

/** All active keys for an email address (from /resend). */
export function resendEmail(env, licenses) {
  const subject = `Your ${app(env)} licence key${licenses.length > 1 ? "s" : ""}`;
  const lines = licenses.map((l) => `  ${planTitle(l.plan)} (${l.seats} Macs): ${l.key}`).join("\n");
  const text = `Here ${licenses.length > 1 ? "are your keys" : "is your key"}:

${lines}

Open ${app(env)} → Settings → Goble Pro, paste the key and click Activate.

Kode lisensi kamu ada di atas. Tempel di Settings → Goble Pro.
If you didn't ask for this, you can ignore this email.
`;
  const html = layout(
    env,
    `<h2 style="margin-top:0">Your licence key${licenses.length > 1 ? "s" : ""}</h2>
${licenses.map((l) => `<p style="margin-bottom:4px">${planTitle(l.plan)} · ${l.seats} Macs</p>${codeBox(l.key)}`).join("")}
<p>Open ${esc(app(env))} → <b>Settings → Goble Pro</b>, paste the key and click <b>Activate</b>.</p>
<p style="color:#555">🇮🇩 Kode lisensi kamu ada di atas. Tempel di Settings → Goble Pro.</p>
<p style="color:#86868b;font-size:13px">If you didn't ask for this, you can ignore this email.</p>`,
  );
  return { subject, html, text };
}

/** One-time "free my Macs" code (from /reset-request). */
export function resetEmail(env, { key, code, minutes }) {
  const subject = `Your ${app(env)} reset code: ${code}`;
  const hint = `•••• ${String(key).slice(-4)}`;
  const text = `Someone (hopefully you) asked to free all Macs using the licence key ${hint}.

Reset code: ${code}

Paste it in ${app(env)} → Settings → Goble Pro → Free my Macs. It expires in ${minutes} minutes.
If you didn't ask for this, ignore this email; nothing changes.
`;
  const html = layout(
    env,
    `<h2 style="margin-top:0">Free your Macs</h2>
<p>Someone (hopefully you) asked to free all Macs using the licence key <b>${esc(hint)}</b>.</p>${codeBox(code)}
<p>Paste it in ${esc(app(env))} → <b>Settings → Goble Pro → Free my Macs</b>. It expires in ${minutes} minutes.</p>
<p style="color:#86868b;font-size:13px">If you didn't ask for this, ignore this email; nothing changes.</p>`,
  );
  return { subject, html, text };
}
