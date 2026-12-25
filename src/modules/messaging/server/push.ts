import "server-only";
import { createPrivateKey, sign, type KeyObject } from "node:crypto";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import { serverKeyClient } from "@/core/auth/supabase";

/**
 * Web push (Phase 1 section 11.4; Ibrahim's requirement 5: a pending lead alerts staff).
 *
 * A push carries NO content. It only wakes the device; HomeDesk's own page script then asks
 * HomeDesk (signed in) for the newest notification and shows it. So no customer or job detail
 * ever passes through the browser makers' push services, and no message encryption is needed.
 *
 * Nothing is sent until the keys exist (the same rule as email, DL-029):
 *   PUSH_PROVIDER unset       -> web push when NEXT_PUBLIC_VAPID_PUBLIC_KEY (or VAPID_PUBLIC_KEY) and
 *                                VAPID_PRIVATE_KEY are set, with VAPID_SUBJECT or an https
 *                                NEXT_PUBLIC_SITE_URL as the sender's address; otherwise "none"
 *   PUSH_PROVIDER=none        -> never send
 *   PUSH_PROVIDER=test-outbox -> writes each push to HOMEDESK_TEST_OUTBOX_DIR (tests only,
 *                                refused on a production deployment)
 * The keys are made once (docs/push-setup.md) and live only in Vercel's settings.
 */

type Provider = "none" | "webpush" | "test-outbox";

function provider(): Provider {
  const p = process.env.PUSH_PROVIDER;
  if (p === "none" || p === "test-outbox") return p;
  return vapidKeys() ? "webpush" : "none";
}

interface Vapid {
  publicKey: string;
  privateKey: KeyObject;
  subject: string;
}

const b64url = (b: Buffer) =>
  b.toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const fromB64url = (s: string) => Buffer.from(s.replace(/-/g, "+").replace(/_/g, "/"), "base64");

let cached: { raw: string; vapid: Vapid | null } | null = null;

/** The site's push keys, or null when they are missing or not valid. */
function vapidKeys(): Vapid | null {
  const pub = (process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY || process.env.VAPID_PUBLIC_KEY)?.trim();
  const priv = process.env.VAPID_PRIVATE_KEY?.trim();
  // Push services want a way to reach the sender: VAPID_SUBJECT, or else the site's own address,
  // which they accept too (DL-5215).
  const subject = (process.env.VAPID_SUBJECT || process.env.NEXT_PUBLIC_SITE_URL)?.trim();
  const raw = `${pub}|${priv}|${subject}`;
  if (cached?.raw === raw) return cached.vapid;
  let vapid: Vapid | null = null;
  try {
    if (pub && priv && subject && /^(mailto:|https:\/\/)/.test(subject)) {
      const p = fromB64url(pub);
      const d = fromB64url(priv);
      if (p.length === 65 && p[0] === 4 && d.length === 32) {
        const privateKey = createPrivateKey({
          key: {
            kty: "EC",
            crv: "P-256",
            d: b64url(d),
            x: b64url(p.subarray(1, 33)),
            y: b64url(p.subarray(33, 65)),
          },
          format: "jwk",
        });
        vapid = { publicKey: pub, privateKey, subject };
      }
    }
  } catch {
    vapid = null;
  }
  cached = { raw, vapid };
  return vapid;
}

/** True when someone started setting push up but it cannot send: a key is missing or not valid. */
export function pushSetupProblem(): boolean {
  if (process.env.PUSH_PROVIDER) return false;
  const started = Boolean(
    process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY ||
    process.env.VAPID_PUBLIC_KEY ||
    process.env.VAPID_PRIVATE_KEY,
  );
  return started && !vapidKeys();
}

/** The public key browsers need to subscribe, or null when push is not set up. */
export function pushPublicKey(): string | null {
  const p = provider();
  if (p === "webpush") return vapidKeys()?.publicKey ?? null;
  if (p === "test-outbox" && process.env.VERCEL_ENV !== "production")
    return (
      (process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY || process.env.VAPID_PUBLIC_KEY)?.trim() ||
      "test-outbox-key"
    );
  return null;
}

/** The signed token that proves to the push service that this site sent the push (RFC 8292). */
export function vapidToken(endpoint: string, vapid: Vapid, nowSeconds: number): string {
  const header = b64url(Buffer.from(JSON.stringify({ typ: "JWT", alg: "ES256" })));
  const body = b64url(
    Buffer.from(
      JSON.stringify({
        aud: new URL(endpoint).origin,
        exp: nowSeconds + 12 * 3600,
        sub: vapid.subject,
      }),
    ),
  );
  const signature = sign("sha256", Buffer.from(`${header}.${body}`), {
    key: vapid.privateKey,
    dsaEncoding: "ieee-p1363",
  });
  return `${header}.${body}.${b64url(signature)}`;
}

type PushOutcome = "sent" | "gone" | "failed";

async function sendOne(endpoint: string): Promise<PushOutcome> {
  const p = provider();
  if (p === "test-outbox") {
    const dir = process.env.HOMEDESK_TEST_OUTBOX_DIR;
    if (!dir || process.env.VERCEL_ENV === "production") return "failed";
    await mkdir(dir, { recursive: true });
    const name = `push-${Date.now()}-${Math.random().toString(36).slice(2)}.json`;
    await writeFile(path.join(dir, name), JSON.stringify({ endpoint }));
    return "sent";
  }
  const vapid = vapidKeys();
  if (p !== "webpush" || !vapid) return "failed";
  const res = await fetch(endpoint, {
    method: "POST",
    headers: {
      TTL: "86400",
      Urgency: "high",
      "Content-Length": "0",
      Authorization: `vapid t=${vapidToken(endpoint, vapid, Math.floor(Date.now() / 1000))}, k=${vapid.publicKey}`,
    },
    signal: AbortSignal.timeout(8000),
  });
  if (res.status === 404 || res.status === 410) return "gone";
  return res.ok ? "sent" : "failed";
}

/**
 * Sends every push now due (one company, or all when tenantId is null). Each notification is
 * handed out once by the database, so two runs at the same moment never send it twice. A device
 * the push service no longer knows is switched off. Returns how many pushes went out.
 */
export async function deliverDuePushes(tenantId: string | null): Promise<number> {
  if (provider() === "none") return 0;
  const db = serverKeyClient();
  const { data, error } = await db.rpc("push_take_due", { p_tenant_id: tenantId, p_limit: 200 });
  if (error || !Array.isArray(data)) return 0;
  const rows = data as { notification_id: string; subscription_id: string; endpoint: string }[];
  // One wake-up per device is enough: the device then shows its newest notification.
  const byDevice = new Map(rows.map((r) => [r.subscription_id, r.endpoint]));
  let sent = 0;
  await Promise.all(
    [...byDevice].map(async ([id, endpoint]) => {
      try {
        const outcome = await sendOne(endpoint);
        if (outcome === "sent") sent += 1;
        if (outcome === "gone") await db.rpc("push_subscription_gone", { p_subscription_id: id });
      } catch {
        // A failed push is not retried: the notification is still in the bell.
      }
    }),
  );
  return sent;
}
