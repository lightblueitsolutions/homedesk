import { NextResponse } from "next/server";
import { readAuthorizeRequest } from "@/modules/ai-connector/lib/oauth";
import { loadClient } from "@/modules/ai-connector/server/client";
import { keepRequest } from "@/modules/ai-connector/server/request-cookie";

// The start of an assistant's sign-in (OAuth authorization endpoint, DL-1007). The request is
// checked against the assistant's registration, kept in a server-only cookie, and the person goes
// to the Allow screen (through the normal sign-in first, when they are not signed in). Nothing is
// ever sent back to an address the assistant did not register.
export async function GET(request: Request) {
  const url = new URL(request.url);
  const req = readAuthorizeRequest(Object.fromEntries(url.searchParams.entries()));
  const consent = new URL("/oauth/consent", request.url);
  if (!req) {
    consent.searchParams.set("problem", "invalid");
    return NextResponse.redirect(consent, 303);
  }
  const client = await loadClient(req.clientId);
  if (!client || !client.redirect_uris.includes(req.redirectUri)) {
    consent.searchParams.set("problem", "invalid");
    return NextResponse.redirect(consent, 303);
  }
  await keepRequest(req);
  return NextResponse.redirect(consent, 303);
}
