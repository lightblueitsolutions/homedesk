import { NextResponse } from "next/server";
import { connectorLink, readAuthorizeRequest } from "@/modules/ai-connector/lib/oauth";
import { loadClient } from "@/modules/ai-connector/server/client";
import { originOf } from "@/modules/ai-connector/server/http";
import { keepRequest } from "@/modules/ai-connector/server/request-cookie";

// The start of an assistant's sign-in (OAuth authorization endpoint, DL-1007). The request is
// checked against the assistant's registration, kept in a server-only cookie, and the person goes
// to the Allow screen (through the normal sign-in first, when they are not signed in). Nothing is
// ever sent back to an address the assistant did not register.
export async function GET(request: Request) {
  const url = new URL(request.url);
  const req = readAuthorizeRequest(Object.fromEntries(url.searchParams.entries()));
  const consent = new URL("/oauth/consent", request.url);
  // RFC 8707: a sign-in for any other resource than this connector link is not ours to give.
  const resource = url.searchParams.get("resource");
  if (!req || (resource !== null && resource !== connectorLink(originOf(request)))) {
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
