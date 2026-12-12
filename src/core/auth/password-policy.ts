// Phase 1 section 4.4 and assumption 01-13: at least 8 characters, at least one letter and one number.
export const PASSWORD_MIN = 8;
export const PASSWORD_MAX = 72; // the hashing limit of Supabase Auth

export type PasswordProblem = "too_short" | "too_long" | "needs_letter" | "needs_number";

export function passwordProblem(password: string): PasswordProblem | null {
  if (password.length < PASSWORD_MIN) return "too_short";
  if (new TextEncoder().encode(password).length > PASSWORD_MAX) return "too_long";
  if (!/\p{L}/u.test(password)) return "needs_letter";
  if (!/\p{N}/u.test(password)) return "needs_number";
  return null;
}

/** Usernames are typed in any case and kept in lowercase (standard 5.1). */
export function normaliseUsername(v: string): string {
  return v.trim().toLowerCase();
}

/**
 * Standard 5.1 (DL-2860): lowercase letters, numbers, dot, hyphen and underscore; 3 to 30
 * characters; starts and ends with a letter or number. Same rule as app.username_is_valid.
 */
export const USERNAME_PATTERN = /^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$/;

export function isValidUsername(v: string): boolean {
  return USERNAME_PATTERN.test(v);
}

/** What a person may type to sign in: a username, an email or a mobile number (DL-2863). */
export const IDENTITY_MAX = 254;

/** Sign-in codes are 6 digits. */
export function isCode(v: string): boolean {
  return /^[0-9]{6}$/.test(v);
}
