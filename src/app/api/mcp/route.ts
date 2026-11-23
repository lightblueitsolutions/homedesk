import { NextResponse } from "next/server";
import { visitorIp } from "@/core/auth/request";
import { MCP_PATH } from "@/modules/ai-connector/lib/oauth";
import { checkAccessToken } from "@/modules/ai-connector/server/connector";
import { aiJson, corsHeaders, originOf, preflight } from "@/modules/ai-connector/server/http";
import { countUse, handleMcp } from "@/modules/ai-connector/server/mcp";

// The connector link (DL-1007): HomeDesk's MCP server. Every request must carry an access token
// from HomeDesk's own sign-in; without one the assistant is told where to sign in.
export const dynamic = "force-dynamic";

const MAX_BODY = 65_536;

function signInNeeded(request: Request, error?: string) {
  const metadata = `${originOf(request)}/.well-known/oauth-protected-resource${MCP_PATH}`;
  const challenge = error
    ? `Bearer error="${error}", resource_metadata="${metadata}"`
    : `Bearer resource_metadata="${metadata}"`;
  return aiJson({ error: error ?? "unauthorized" }, 401, { "WWW-Authenticate": challenge });
}

export async function POST(request: Request) {
  const auth = request.headers.get("authorization") ?? "";
  const token = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(auth)?.[1];
  if (!token) return signInNeeded(request, auth ? "invalid_token" : undefined);

  const text = await request.text();
  let body: unknown;
  let parsed = text.length <= MAX_BODY;
  if (parsed) {
    try {
      body = JSON.parse(text);
    } catch {
      parsed = false;
    }
  }

  // Every message in a batch counts toward the limits, and so does every change (review S1).
  const use = parsed ? countUse(body) : { calls: 1, changes: 0 };
  const used = await checkAccessToken(token, visitorIp(request.headers), use);
  if (!used.ok) {
    if (used.error === "rate_limited")
      return aiJson({ error: "rate_limited" }, 429, { "Retry-After": "60" });
    if (used.error === "unavailable") return aiJson({ error: "temporarily_unavailable" }, 503);
    return signInNeeded(request, "invalid_token");
  }
  if (text.length > MAX_BODY) return aiJson({ error: "too_large" }, 413);
  if (!parsed)
    return aiJson(
      { jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error." } },
      400,
    );
  const answer = await handleMcp(body, used.ctx);
  if (answer === null) return new NextResponse(null, { status: 202, headers: corsHeaders });
  return aiJson(answer);
}

// No server-to-assistant stream and no server-held sessions in this version.
export function GET() {
  return aiJson({ error: "method_not_allowed" }, 405, { Allow: "POST, OPTIONS" });
}

export function DELETE() {
  return aiJson({ error: "method_not_allowed" }, 405, { Allow: "POST, OPTIONS" });
}

export function OPTIONS() {
  return preflight();
}
