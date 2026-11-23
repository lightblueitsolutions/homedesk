import "server-only";
import { cookies } from "next/headers";
import type { AuthorizeRequest } from "../lib/oauth";

// While the person signs in and decides, the assistant's sign-in request waits in a short-lived
// cookie that only this server can read (never in the page, so the Allow form cannot be changed
// to send the code somewhere else).
const NAME = "hd_ai_authorize";

export async function keepRequest(req: AuthorizeRequest): Promise<void> {
  (await cookies()).set(NAME, Buffer.from(JSON.stringify(req)).toString("base64url"), {
    httpOnly: true,
    sameSite: "lax",
    secure: process.env.NODE_ENV === "production",
    path: "/",
    maxAge: 900,
  });
}

export async function readRequest(): Promise<AuthorizeRequest | null> {
  const raw = (await cookies()).get(NAME)?.value;
  if (!raw || raw.length > 3000) return null;
  try {
    const v = JSON.parse(Buffer.from(raw, "base64url").toString("utf8")) as AuthorizeRequest;
    return typeof v.clientId === "string" &&
      typeof v.redirectUri === "string" &&
      typeof v.codeChallenge === "string"
      ? v
      : null;
  } catch {
    return null;
  }
}

export async function forgetRequest(): Promise<void> {
  (await cookies()).delete(NAME);
}
