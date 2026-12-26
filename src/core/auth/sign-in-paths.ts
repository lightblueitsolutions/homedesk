/**
 * The requests the host's firewall counts together per internet address: 30 a minute (TC-P22M4-21,
 * DL-5261). The rule itself lives in Vercel (docs/supabase-auth-settings.md) and holds this same
 * list; sign-in-paths.test.ts fails when a sign-in path is in neither list below.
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
  // The Product Admin console's own forms, on its own address.
  "/sign-in",
  "/sign-in/app",
  "/sign-in/code",
  "/sign-in/resend",
  "/set-up",
  "/set-up/details",
];

/**
 * Not counted by the rule. An open screen's sign of life, signing out and Supabase's own email call
 * are no tries. The last two are for people who are signed in already; the app's own limit of 30 a
 * minute holds them.
 */
export const NOT_COUNTED_PATHS = [
  "/api/auth/heartbeat",
  "/api/auth/send-email",
  "/api/auth/sign-out",
  "/api/me/password",
  "/api/access/owner-handover",
];
