// Standard 6.1 §1.9 (DL-3643): database refusals carry short, stable codes, and this is the one place
// that turns them into what a screen shows.
//
// Database functions raise with the code(s) in HINT, comma-separated ("not_allowed",
// "amount_invalid,note_required"); their message text is for developers and never reaches a screen.
// A few Postgres error classes stand for a code when a function gave none. Anything unknown becomes
// "failed" (a plain "Something went wrong" message) and is logged on the server with the code only.

/** Codes every module may use, with their message in core.errors.<code>. */
export const SHARED_ERROR_CODES = [
  "failed",
  "not_allowed",
  "not_found",
  "value_invalid",
  "in_use",
  "conflict",
] as const;
export type SharedErrorCode = (typeof SHARED_ERROR_CODES)[number];

/** Postgres error classes that stand for a shared code when the function gave no hint. */
const SQLSTATE_CODES: Record<string, SharedErrorCode> = {
  "42501": "not_allowed", // insufficient privilege: refused by a rule
  P0002: "not_found", // no data found
  "22023": "value_invalid", // invalid parameter value
  "23503": "in_use", // still referenced by other records
  "23505": "conflict", // already exists
};

export type DbError = { hint?: string | null; code?: string | null } | null | undefined;

function logUnknown(e: NonNullable<DbError>) {
  // Server side only, code and hint only: never the message, which may quote what was typed.
  if (typeof window === "undefined") {
    console.warn("[errors] unknown database refusal", {
      code: e.code ?? null,
      hint: e.hint ?? null,
    });
  }
}

/**
 * The codes a database refusal carries, limited to the ones a screen knows (`known`). When no known
 * code is in the hint, the error class decides (the module's own list, or the shared one). Never
 * returns raw text.
 */
export function errorCodesFrom<K extends string>(
  e: DbError,
  known: ReadonlySet<string> | readonly string[],
  sqlstates?: Partial<Record<string, K>>,
): K[] {
  const knownSet = known instanceof Set ? known : new Set<string>(known as readonly string[]);
  if (!e) return ["failed" as K];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => knownSet.has(p)) as K[];
  if (parts.length) return parts;
  // A module may give its own error classes; otherwise the shared ones apply.
  const map = (sqlstates ?? SQLSTATE_CODES) as Partial<Record<string, string>>;
  const byState = (e.code ? map[e.code] : undefined) as K | undefined;
  if (byState && (sqlstates || knownSet.has(byState))) return [byState];
  logUnknown(e);
  return ["failed" as K];
}

/** Language key for a shared code; anything else is the generic message. */
export function sharedErrorKey(code: string): string {
  return (SHARED_ERROR_CODES as readonly string[]).includes(code)
    ? `core.errors.${code}`
    : "core.errors.failed";
}
