#!/usr/bin/env node
// Creates the Ed25519 key pair that signs Goble Pro licences. Run ONCE, then:
//   • paste PUBLIC into ProStore.publicKeyBase64 (GobleNotch/Core/Pro/ProStore.swift)
//   • cd server/license-worker && npx wrangler secret put LICENSE_PRIVATE_KEY   (paste PRIVATE)
//     (the Worker derives the public key from it; LICENSE_PUBLIC_KEY is optional)
// Full runbook: docs/LICENSING.md
// Keep the private key out of git and somewhere safe (a password manager).
// Losing it means new licences can't be signed; leaking it means anyone can make them.
import { generateKeyPairSync } from "node:crypto";

const { publicKey, privateKey } = generateKeyPairSync("ed25519");
const pub = Buffer.from(publicKey.export({ format: "jwk" }).x, "base64url").toString("base64");
const priv = privateKey.export({ format: "der", type: "pkcs8" }).toString("base64");

console.log("PUBLIC  (app + worker):", pub);
console.log("PRIVATE (worker secret only):", priv);
