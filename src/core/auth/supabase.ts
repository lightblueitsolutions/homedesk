import "server-only";
import { cookies } from "next/headers";
import { connection } from "next/server";
import { createServerClient } from "@supabase/ssr";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { supabasePublishableKey, supabaseUrl } from "./config";

/**
 * Sign-in cookies: readable only by the server (httpOnly), sent only over HTTPS in production,
 * and never on requests started by other websites.
 */
export const authCookieOptions = {
  httpOnly: true,
  sameSite: "lax" as const,
  secure: process.env.NODE_ENV === "production",
  path: "/",
};

/** False for a visitor without a sign-in cookie: there is nobody to ask the database about. */
export async function hasSignInCookie(): Promise<boolean> {
  await connection();
  return (await cookies()).getAll().some((c) => /^sb-.+-auth-token(\.\d+)?$/.test(c.name));
}

/** Acts as the signed-in person: every query goes through row level security. */
export async function userClient(): Promise<SupabaseClient> {
  // Only for a real request: never while Next.js builds a page ahead or prefetches it, so no
  // person's data is read, and no database work is done, for a page nobody has opened (DL-2830).
  await connection();
  const store = await cookies();
  return createServerClient(supabaseUrl(), supabasePublishableKey(), {
    cookieOptions: authCookieOptions,
    cookies: {
      getAll: () => store.getAll(),
      setAll: (list) => {
        try {
          for (const c of list) store.set(c.name, c.value, { ...c.options, ...authCookieOptions });
        } catch {
          // Called from a page render, where cookies are read-only; the proxy refreshes them.
        }
      },
    },
  });
}

/**
 * The server key. Used only for the sign-in steps before anyone is signed in, for setting a
 * password from a one-time link, and for provisioning. Never for a signed-in person's data, and
 * never in the browser (this file cannot be imported there).
 */
export function serverKeyClient(): SupabaseClient {
  const key = process.env.SUPABASE_SECRET_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key) throw new Error("The Supabase server key is not set.");
  return createClient(supabaseUrl(), key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
}

/** A throwaway client for one Supabase Auth call whose session is handed to the cookie client. */
export function bareAuthClient(): SupabaseClient {
  return createClient(supabaseUrl(), supabasePublishableKey(), {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
}
