import { readFile, rm } from "node:fs/promises";
import path from "node:path";
import { request, type APIRequestContext } from "@playwright/test";

/** Who a browser gate visits a page as. The saved sign-ins are made once by auth.setup.ts. */
export type Who = "owner" | "staff" | "field" | "platform" | "support" | "nobody";

export const signedInAs: Record<
  Exclude<Who, "nobody">,
  { username: string; portal: "staff" | "platform" }
> = {
  owner: { username: "demo.owner", portal: "staff" },
  staff: { username: "demo.manager", portal: "staff" },
  field: { username: "demo.field1", portal: "staff" },
  platform: { username: "test.admin", portal: "platform" },
  support: { username: "test.support", portal: "platform" },
};

export const stateDir = path.join("test-results", ".auth");

export function storageStateFor(who: Who): string | { cookies: []; origins: [] } {
  return who === "nobody" ? { cookies: [], origins: [] } : path.join(stateDir, `${who}.json`);
}

export function testPassword(): string {
  const p = process.env.TEST_USER_PASSWORD;
  if (!p) throw new Error("TEST_USER_PASSWORD is not set (see playwright.config.ts).");
  return p;
}

export const DEMO_TENANT = "d1000000-0000-4000-8000-000000000000";
export const SEPT_TENANT = "e2000000-0000-4000-8000-000000000000";
export const staffIds = {
  "demo.owner": "d1c00000-0000-4000-8000-000000000001",
  "demo.manager": "d1c00000-0000-4000-8000-000000000002",
  "demo.reception": "d1c00000-0000-4000-8000-000000000003",
  "demo.cashier": "d1c00000-0000-4000-8000-000000000004",
  "demo.verifier": "d1c00000-0000-4000-8000-000000000005",
  "demo.field1": "d1c00000-0000-4000-8000-000000000006",
  "demo.field2": "d1c00000-0000-4000-8000-000000000007",
  "sept.owner": "e2c00000-0000-4000-8000-000000000001",
  "sept.field1": "e2c00000-0000-4000-8000-000000000002",
  "sept.manager": "e2c00000-0000-4000-8000-000000000003",
} as const;

/**
 * A fresh cookie jar that talks to HomeDesk like a page of the site does. Each jar comes from its
 * own made-up internet address (the 198.18.0.0/15 test range), so the address limit counts each
 * test's failures separately, as it would for separate real visitors.
 */
export async function newVisitor(
  baseURL: string,
  headers: Record<string, string> = {},
): Promise<APIRequestContext> {
  const ip = `198.18.${Math.floor(Math.random() * 256)}.${1 + Math.floor(Math.random() * 254)}`;
  return request.newContext({
    baseURL,
    extraHTTPHeaders: { origin: baseURL, "x-forwarded-for": ip, ...headers },
  });
}

/** The email code most recently sent to an address (test outbox only). */
export async function lastCodeFor(email: string): Promise<string> {
  const dir = process.env.HOMEDESK_TEST_OUTBOX_DIR;
  if (!dir) throw new Error("HOMEDESK_TEST_OUTBOX_DIR is not set.");
  const file = path.join(dir, `${email.replace(/[^a-z0-9@.]/gi, "_")}.json`);
  const msg = JSON.parse(await readFile(file, "utf8")) as { text: string };
  await rm(file);
  const code = msg.text.match(/\b\d{6}\b/)?.[0];
  if (!code) throw new Error("No code in the message.");
  return code;
}

export const SUPER_ADMIN_EMAIL = "test.admin@example.invalid";
export const SUPPORT_EMAIL = "test.support@example.invalid";

/**
 * Signs in through HomeDesk's own route (and the email code for the super admin).
 * Returns the jar, now holding the httpOnly sign-in cookies.
 */
export async function signIn(
  baseURL: string,
  username: string,
  portal: "staff" | "platform" = "staff",
  headers: Record<string, string> = {},
) {
  const jar = await newVisitor(baseURL, headers);
  const res = await jar.post("/api/auth/sign-in", {
    data: { portal, username, password: testPassword() },
  });
  if (!res.ok())
    throw new Error(`Sign-in as ${username} failed: ${res.status()} ${await res.text()}`);
  const { next } = (await res.json()) as { next: string };
  if (next.endsWith("/code")) {
    const code = await lastCodeFor(username === "test.support" ? SUPPORT_EMAIL : SUPER_ADMIN_EMAIL);
    const v = await jar.post("/api/auth/code", { data: { code } });
    if (!v.ok()) throw new Error(`Code for ${username} refused: ${v.status()}`);
  }
  return jar;
}

/** The Supabase access token inside the sign-in cookies (for calling the database directly). */
export async function accessTokenOf(jar: APIRequestContext): Promise<string> {
  const state = await jar.storageState();
  const parts = state.cookies
    .filter((c) => /^sb-.*-auth-token(\.\d+)?$/.test(c.name))
    .sort((a, b) => a.name.localeCompare(b.name, "en", { numeric: true }))
    .map((c) => c.value)
    .join("");
  const raw = parts.startsWith("base64-")
    ? Buffer.from(parts.slice(7), "base64url").toString("utf8")
    : parts;
  return (JSON.parse(raw) as { access_token: string }).access_token;
}
