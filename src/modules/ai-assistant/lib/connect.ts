/** The AI connect page (standard 6.1 §22.2): shared names and checks. Pure. */

/** Keeps Supabase's authorization id through the sign-in and its email code (15 minutes). */
export const CONNECT_COOKIE = "hd_ai_connect";

export const validAuthorizationId = (v: unknown): v is string =>
  typeof v === "string" && /^[A-Za-z0-9_-]{8,200}$/.test(v);

/** The pages the sign-in lands on; the proxy sends a pending connect request on from there. */
export const LANDING_PATHS = ["/", "/field"];
