import { visitorIp } from "@/core/auth/request";
import { signInAttempts } from "@/core/auth/throttle";
import { SCOPE } from "@/modules/ai-connector/lib/oauth";
import { exchangeCode, refreshTokens } from "@/modules/ai-connector/server/connector";
import { aiJson, preflight, readBody } from "@/modules/ai-connector/server/http";

// The token endpoint (OAuth 2.1): a one-time code plus its PKCE proof, or a refresh token, for a
// new token pair. Public clients only. The address limit of the sign-in routes applies.
const str = (v: unknown, max = 600): string | null =>
  typeof v === "string" && v.length > 0 && v.length <= max ? v : null;

export async function POST(request: Request) {
  const ip = visitorIp(request.headers);
  if (!signInAttempts.allow(ip)) return aiJson({ error: "slow_down" }, 429);
  const body = await readBody(request);
  if (!body) return aiJson({ error: "invalid_request" }, 400);
  const clientId = str(body.client_id, 80);
  if (!clientId) return aiJson({ error: "invalid_client" }, 401);

  let result;
  if (body.grant_type === "authorization_code") {
    const code = str(body.code, 100);
    const redirectUri = str(body.redirect_uri, 500);
    const verifier = str(body.code_verifier, 128);
    if (!code || !redirectUri || !verifier) return aiJson({ error: "invalid_request" }, 400);
    result = await exchangeCode({ code, clientId, redirectUri, verifier }, ip);
  } else if (body.grant_type === "refresh_token") {
    const refreshToken = str(body.refresh_token, 100);
    if (!refreshToken) return aiJson({ error: "invalid_request" }, 400);
    result = await refreshTokens({ refreshToken, clientId });
  } else {
    return aiJson({ error: "unsupported_grant_type" }, 400);
  }

  if (!result.ok)
    return aiJson({ error: result.error }, result.error === "temporarily_unavailable" ? 503 : 400);
  return aiJson({ ...result.tokens, token_type: "Bearer", scope: SCOPE });
}

export function OPTIONS() {
  return preflight();
}
