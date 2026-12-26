/**
 * The requests the host's firewall counts together per internet address: 30 a minute (TC-P22M4-21,
 * DL-5261). The rule itself lives in Vercel (docs/supabase-auth-settings.md) and holds this same
 * list; sign-in-paths.test.ts fails when a path under /api/auth/ is in neither list below.
 */
export const SIGN_IN_PATHS = [
  "/api/auth/sign-in",
  "/api/auth/code-only/start",
  "/api/auth/code-only/verify",
  "/api/auth/code",
  "/api/auth/code/resend",
  "/api/auth/link",
  "/api/auth/new-password",
  "/api/auth/two-factor/app",
  "/api/auth/two-factor/backup",
  "/api/auth/two-factor/setup",
  "/api/auth/two-factor/use-app",
  "/api/auth/two-factor/use-email",
];

/** Not a try to sign in: an open screen's sign of life, signing out, Supabase's own email call. */
export const NOT_COUNTED_PATHS = [
  "/api/auth/heartbeat",
  "/api/auth/send-email",
  "/api/auth/sign-out",
];
