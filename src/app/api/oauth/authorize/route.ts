import { NextResponse } from "next/server";
import { getAccess } from "@/core/auth/access";
import { isSameOrigin, siteOrigin, visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { returnUrl } from "@/modules/ai-connector/lib/oauth";
import { loadClient } from "@/modules/ai-connector/server/client";
import { forgetRequest, readRequest } from "@/modules/ai-connector/server/request-cookie";

// Allow or Cancel on the Allow screen. The screen then goes to the address this answers with (a
// plain page change: the site's form-action rule does not allow a form to land on another site).
// Only from a page of this site, only for the request kept
// in the server-only cookie, and only back to an address the assistant registered. On Allow the
// database checks everything again (switch, role permission, staff only) and makes a one-time
// code (5 minutes) that only this assistant, with its PKCE proof, can exchange.
export async function POST(request: Request) {
  const go = (redirect: string) =>
    NextResponse.json({ redirect }, { headers: { "Cache-Control": "no-store" } });
  if (!isSameOrigin(request)) return NextResponse.json({ error: "forbidden" }, { status: 403 });
  const req = await readRequest();
  const client = req ? await loadClient(req.clientId) : null;
  if (!req || !client || !client.redirect_uris.includes(req.redirectUri))
    return go("/oauth/consent?problem=invalid");

  const body = (await request.json().catch(() => null)) as {
    decision?: unknown;
    request_id?: unknown;
  } | null;
  const decision = body?.decision;
  // The screen the person tapped must be for the request waiting now (review B2). If another tab
  // started a different request meanwhile, nothing is approved and nothing is sent anywhere.
  if (body?.request_id !== req.requestId) return go("/oauth/consent?problem=replaced");
  const issuer = siteOrigin(request);
  const back = (params: Record<string, string | null>) =>
    go(returnUrl(req.redirectUri, { ...params, state: req.state }, issuer));

  await forgetRequest();
  if (decision !== "allow") return back({ error: "access_denied" });

  const me = await getAccess();
  const sessionId = me?.kind === "staff" ? await currentSessionId() : null;
  if (!sessionId) return back({ error: "access_denied" });
  const { data, error } = await serverKeyClient().rpc("ai_authorize", {
    p_session_id: sessionId,
    p_ip: visitorIp(request.headers),
    p_client_id: req.clientId,
    p_redirect_uri: req.redirectUri,
    p_code_challenge: req.codeChallenge,
  });
  const code = (data as { code?: string } | null)?.code;
  if (error || !code) return back({ error: "access_denied" });
  return back({ code });
}
