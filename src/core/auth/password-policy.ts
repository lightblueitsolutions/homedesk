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

/** Usernames: lowercase letters, numbers, dot and dash, 4 to 30 characters. Typed any case. */
export function normaliseUsername(v: string): string {
  return v.trim().toLowerCase();
}

export function isValidUsername(v: string): boolean {
  return /^[a-z0-9.-]{4,30}$/.test(v);
}

/** Sign-in codes are 6 digits. */
export function isCode(v: string): boolean {
  return /^[0-9]{6}$/.test(v);
}
