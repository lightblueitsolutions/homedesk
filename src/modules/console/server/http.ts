import "server-only";
import { after, type NextRequest } from "next/server";
import { CONSOLE_HEADERS } from "@/core/auth/console-address";
import { siteOrigin } from "@/core/auth/request";
import { AttemptWindow } from "@/core/auth/throttle";
import type { Typed } from "../forms";
import { sendWaitingEmails } from "./emails";

// Small shared pieces of every console answer: moving on, cookies, typed text, waiting emails.

export const go = (to: string, cookie?: string): Response => {
  const headers = new Headers({ ...CONSOLE_HEADERS, Location: to });
  if (cookie) headers.append("Set-Cookie", cookie);
  return new Response(null, { status: 303, headers });
};

const FLAGS = "Path=/; Secure; HttpOnly; SameSite=Strict";
export const setCookie = (name: string, value: string): string => `${name}=${value}; ${FLAGS}`;
export const dropCookie = (name: string): string => `${name}=; Max-Age=0; ${FLAGS}`;
/** Sends the waiting lock, backup-code and set-up emails once the answer has gone out. */
export function emailsAfter(request: NextRequest) {
  after(async () => {
    // The every-minute job sends whatever fails here.
    await sendWaitingEmails(siteOrigin(request)).catch(() => 0);
  });
}

export async function typedIn(request: NextRequest): Promise<Typed> {
  const body = await request.formData();
  const typed: Typed = {};
  for (const [k, v] of body) if (typeof v === "string") typed[k] = cut(v, 2000);
  return typed;
}

/** At most `n` letters, without what the database cannot keep: a zero character or half a letter. */
export const cut = (typed: string, n: number): string =>
  typed
    .replaceAll("\u0000", "")
    .slice(0, n)
    .replace(/[\uD800-\uDBFF]$/, "");

// One brake per server for every console sign-in step, in front of the database's own lock.
export const attempts = new AttemptWindow(30);
