#!/usr/bin/env node
// Creates sign-ins that cannot be made from a screen: the super admin, the demo Owner, and (local
// tests only) a sign-in for every seeded staff member. Passwords come ONLY from environment
// variables and are never printed, logged or written anywhere. HomeDesk's database stores only a
// bcrypt hash; Supabase Auth gets a random password nobody knows (DL-030). Safe to run again: it
// updates passwords and links instead of making duplicates. Running it again for the super admin
// also unlocks them after 5 wrong tries.
//
//   NEXT_PUBLIC_SUPABASE_URL, SUPABASE_SECRET_KEY         which Supabase project, and its server key
//
//   Super admin (skipped when SUPER_ADMIN_PASSWORD is empty):
//     SUPER_ADMIN_USERNAME, SUPER_ADMIN_EMAIL (receives the sign-in codes), SUPER_ADMIN_PASSWORD,
//     SUPER_ADMIN_NAME (optional)
//
//   Demo Owner of Demo Healthcare (skipped when DEMO_OWNER_PASSWORD is empty):
//     DEMO_OWNER_USERNAME (default "demo"), DEMO_OWNER_PASSWORD
//     The demo account MUST be disabled or its password changed before any real tenant uses
//     this project (docs/tier-c/p1-m1-login-and-access.md, card TC-P1M1-06).
//
//   node scripts/provision-accounts.mjs --test-users
//     Local and CI test databases only (refused for any non-local address): every seeded staff
//     member of both seed tenants, plus the super admin "test.admin" and the Support user
//     "test.support" (Phase 4), gets TEST_USER_PASSWORD.

import { randomBytes } from "node:crypto";
import { createClient } from "@supabase/supabase-js";

const DEMO_TENANT_OWNER_STAFF_ID = "d1c00000-0000-4000-8000-000000000001";
const SEED_TENANTS = [
  "d1000000-0000-4000-8000-000000000000",
  "e2000000-0000-4000-8000-000000000000",
];

const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.SUPABASE_SECRET_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!url || !key)
  fail(
    "Set NEXT_PUBLIC_SUPABASE_URL and SUPABASE_SECRET_KEY (or the older SUPABASE_SERVICE_ROLE_KEY).",
  );

const admin = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
const testMode = process.argv.includes("--test-users");

function fail(message) {
  console.error(`provision-accounts: ${message}`);
  process.exit(1);
}

// Same rule as src/core/auth/password-policy.ts (assumption 01-13).
function passwordProblem(p) {
  if (p.length < 8) return "is shorter than 8 characters";
  if (new TextEncoder().encode(p).length > 72) return "is longer than 72 bytes";
  if (!/\p{L}/u.test(p)) return "has no letter";
  if (!/\p{N}/u.test(p)) return "has no number";
  return null;
}

function checkPassword(name, value) {
  const problem = passwordProblem(value);
  if (problem)
    fail(`${name} ${problem}. Choose a stronger one; the policy is not relaxed for scripts.`);
}

// Hidden Supabase Auth address: random, never derived from an id or a username (DL-030).
const newLoginEmail = (kind) =>
  `${kind === "staff" ? "s" : "p"}.${randomBytes(16).toString("hex")}@login.homedesk.invalid`;
const unusedPassword = () => randomBytes(32).toString("base64url");

/**
 * Makes sure the Supabase Auth user exists (random password, which HomeDesk never uses), then
 * stores the real password's hash in HomeDesk's database.
 */
async function upsertSignIn({ id, kind, password }) {
  let userId = id;
  if (userId) {
    const { error } = await admin.auth.admin.updateUserById(userId, { password: unusedPassword() });
    if (error) userId = undefined;
  }
  if (!userId) {
    const { data, error } = await admin.auth.admin.createUser({
      email: newLoginEmail(kind),
      password: unusedPassword(),
      email_confirm: true,
    });
    if (error || !data.user) fail(`Could not create a sign-in (${error?.message ?? "no user"}).`);
    userId = data.user.id;
  }
  const { error } = await admin.rpc("auth_provision_password", {
    p_user_id: userId,
    p_password: password,
  });
  if (error) fail(`Could not set a password (${error.message}).`);
  return userId;
}

async function provisionStaff(staffId, password, username) {
  const { data: sp, error } = await admin
    .from("staff_profiles")
    .select("id, user_id, username")
    .eq("id", staffId)
    .maybeSingle();
  if (error || !sp) fail(`Staff member ${staffId} was not found. Run the seed first.`);
  const userId = await upsertSignIn({ id: sp.user_id ?? undefined, kind: "staff", password });
  const { error: linkError } = await admin.rpc("auth_provision_staff_login", {
    p_staff_id: sp.id,
    p_user_id: userId,
    p_username: username ?? null,
  });
  if (linkError) fail(`Could not link the sign-in for ${sp.username} (${linkError.message}).`);
  return username ?? sp.username;
}

async function provisionSuperAdmin({ username, email, password, name, role = "super_admin" }) {
  const { data: existing, error: findError } = await admin.rpc("auth_platform_user_id", {
    p_username: username,
  });
  if (findError) fail(`Could not look up the super admin (${findError.message}).`);
  const userId = await upsertSignIn({
    id: typeof existing === "string" ? existing : undefined,
    kind: "platform",
    password,
  });
  const { error } = await admin.rpc("auth_provision_platform_admin", {
    p_user_id: userId,
    p_full_name: name,
    p_username: username,
    p_email: email,
  });
  if (error) fail(`Could not set up the super admin (${error.message}).`);
  // Phase 4: a platform user is a Super admin or a Support user (view only).
  const { error: roleError } = await admin.rpc("auth_provision_platform_role", {
    p_user_id: userId,
    p_role: role,
  });
  if (roleError) fail(`Could not set the platform role (${roleError.message}).`);
}

async function main() {
  if (testMode) {
    const host = new URL(url).hostname;
    if (!["127.0.0.1", "localhost", "::1"].includes(host))
      fail("--test-users only runs against a local Supabase.");
    const password = process.env.TEST_USER_PASSWORD ?? "";
    checkPassword("TEST_USER_PASSWORD", password);
    const { data: staff, error } = await admin
      .from("staff_profiles")
      .select("id")
      .in("tenant_id", SEED_TENANTS);
    if (error) fail(`Could not read the seeded staff (${error.message}).`);
    for (const s of staff) await provisionStaff(s.id, password);
    await provisionSuperAdmin({
      username: "test.admin",
      email: "test.admin@example.invalid",
      password,
      name: "Test Super Admin",
    });
    await provisionSuperAdmin({
      username: "test.support",
      email: "test.support@example.invalid",
      password,
      name: "Test Support",
      role: "support",
    });
    console.log(`Test sign-ins ready: ${staff.length} staff, 1 super admin and 1 Support user.`);
    return;
  }

  let did = 0;
  const saPassword = process.env.SUPER_ADMIN_PASSWORD ?? "";
  if (saPassword) {
    const username = (process.env.SUPER_ADMIN_USERNAME ?? "").trim().toLowerCase();
    const email = (process.env.SUPER_ADMIN_EMAIL ?? "").trim().toLowerCase();
    if (!/^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$/.test(username))
      fail(
        "SUPER_ADMIN_USERNAME must be 3 to 30 lowercase letters, numbers, dots, dashes or underscores, starting and ending with a letter or number.",
      );
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email))
      fail("SUPER_ADMIN_EMAIL must be a real email address (it receives the sign-in codes).");
    checkPassword("SUPER_ADMIN_PASSWORD", saPassword);
    await provisionSuperAdmin({
      username,
      email,
      password: saPassword,
      name: process.env.SUPER_ADMIN_NAME?.trim() || "Super admin",
    });
    console.log(`Super admin "${username}" ready.`);
    did++;
  }

  const demoPassword = process.env.DEMO_OWNER_PASSWORD ?? "";
  if (demoPassword) {
    const username = (process.env.DEMO_OWNER_USERNAME ?? "demo").trim().toLowerCase();
    if (!/^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$/.test(username))
      fail(
        "DEMO_OWNER_USERNAME must be 3 to 30 lowercase letters, numbers, dots, dashes or underscores, starting and ending with a letter or number.",
      );
    checkPassword("DEMO_OWNER_PASSWORD", demoPassword);
    await provisionStaff(DEMO_TENANT_OWNER_STAFF_ID, demoPassword, username);
    console.log(
      `Demo Owner "${username}" ready. Disable it or change its password before any real tenant goes live.`,
    );
    did++;
  }

  if (!did)
    console.log(
      "Nothing to do: set SUPER_ADMIN_PASSWORD and/or DEMO_OWNER_PASSWORD (see the top of this file).",
    );
}

main().catch((e) => fail(e instanceof Error ? e.message : "unexpected error"));
