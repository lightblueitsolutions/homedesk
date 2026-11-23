import "server-only";
import { randomBytes } from "node:crypto";
import { cookies } from "next/headers";
import type { AuthorizeRequest } from "../lib/oauth";

// While the person signs in and decides, the assistant's sign-in request waits in a short-lived
// cookie that only this server can read (never in the page, so the Allow form cannot be changed
// to send the code somewhere else). Each request gets a random id that the Allow screen shows and
// sends back with the decision: a request that another tab put in the cookie meanwhile has a
// different id, so Allow never approves a request the person was not shown (review B2).
const NAME = "hd_ai_authorize";

export interface KeptRequest extends AuthorizeRequest {
  requestId: string;
}

export async function keepRequest(req: AuthorizeRequest): Promise<void> {
  const kept: KeptRequest = { ...req, requestId: randomBytes(16).toString("base64url") };
  (await cookies()).set(NAME, Buffer.from(JSON.stringify(kept)).toString("base64url"), {
    httpOnly: true,
    sameSite: "lax",
    secure: process.env.NODE_ENV === "production",
    path: "/",
    maxAge: 900,
  });
}

export async function readRequest(): Promise<KeptRequest | null> {
  const raw = (await cookies()).get(NAME)?.value;
  if (!raw || raw.length > 3000) return null;
  try {
    const v = JSON.parse(Buffer.from(raw, "base64url").toString("utf8")) as KeptRequest;
    return typeof v.clientId === "string" &&
      typeof v.redirectUri === "string" &&
      typeof v.codeChallenge === "string" &&
      typeof v.requestId === "string" &&
      /^[A-Za-z0-9_-]{22}$/.test(v.requestId)
      ? v
      : null;
  } catch {
    return null;
  }
}

export async function forgetRequest(): Promise<void> {
  (await cookies()).delete(NAME);
}
