import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, rmSync } from "node:fs";
import path from "node:path";
import { hotp, stepAt } from "../../src/core/auth/totp";

// Helpers for the Product Admin Console's browser tests. The database is CI's own: its Product ID
// is a throwaway one, and it is still never printed, pictured or traced.

export const COMPANY = `http://localhost:${process.env.PORT ?? 3100}`;
export const CONSOLE = COMPANY.replace("localhost", "product.admin.console.localhost");
export const ADMIN = "console.one@example.invalid";
export const ADMIN_TWO = "console.two@example.invalid";

export function sql(text: string): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set (see playwright.config.ts).");
  return execFileSync("psql", [url, "-X", "-At", "-v", "ON_ERROR_STOP=1", "-c", text], {
    encoding: "utf8",
  }).trim();
}

export const productId = (): string => sql("select product_id from public.product_identity");

const mailFile = (to: string) =>
  path.join(process.env.HOMEDESK_TEST_OUTBOX_DIR ?? "", `${to}.json`);

export const forgetMail = (to: string) => rmSync(mailFile(to), { force: true });

/** The newest email to an address, or null. */
export function mail(to: string): { subject: string; text: string } | null {
  if (!existsSync(mailFile(to))) return null;
  try {
    return JSON.parse(readFileSync(mailFile(to), "utf8")) as { subject: string; text: string };
  } catch {
    return null; // Still being written.
  }
}

/** A right authenticator code now. The database refuses a code twice, so its memory is cleared. */
export function appCode(secret: string, email = ADMIN): string {
  sql(`update app_auth.console_accounts set totp_last_step = 0 where email = '${email}'`);
  return hotp(secret, stepAt(Date.now()));
}
