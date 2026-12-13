import { NextResponse, type NextRequest } from "next/server";
import { siteOrigin } from "@/core/auth/request";
import { handleBody } from "@/modules/ai-assistant/lib/protocol";
import { CONNECT_COOKIE, validAuthorizationId } from "@/modules/ai-assistant/lib/connect";
import { NeedsSignIn, serverFor } from "@/modules/ai-assistant/server/mcp-server";

/**
 * The one link (standard 6.1 §22.1): https://<HomeDesk>/connect-ai, one MCP endpoint for every
 * company, Streamable HTTP, stateless, JSON answers.
 *
 * GET: Supabase's OAuth server sends the person's browser here with `authorization_id` (the
 * project's authorization path is /connect-ai); it goes on to the connect page (§22.2), with the
 * id also kept in a short-lived cookie so it survives the sign-in and its email code. A person who
 * opens the link in a browser lands on their AI Assistant page.
 * POST: the AI app's MCP messages, with its OAuth access token. Without a good token the answer
 * is 401 with the protected-resource document, so the app starts OAuth by itself.
 */

const VERSION = process.env.VERCEL_GIT_COMMIT_SHA?.slice(0, 7) ?? "dev";
const MAX_BODY = 256 * 1024;

function unauthorized(req: NextRequest, error?: "invalid_token") {
  const meta = `${siteOrigin(req)}/.well-known/oauth-protected-resource/connect-ai`;
  return new NextResponse(
    JSON.stringify({
      error: error ?? "unauthorized",
      error_description: "Sign in to HomeDesk to connect.",
    }),
    {
      status: 401,
      headers: {
        "content-type": "application/json",
        "www-authenticate": `Bearer resource_metadata="${meta}"${error ? `, error="${error}"` : ""}`,
        "cache-control": "no-store",
      },
    },
  );
}

const rpcError = (status: number, code: number, message: string) =>
  NextResponse.json({ jsonrpc: "2.0", id: null, error: { code, message } }, { status });

export async function GET(req: NextRequest) {
  const aid = req.nextUrl.searchParams.get("authorization_id");
  if (validAuthorizationId(aid)) {
    const res = NextResponse.redirect(
      new URL(`/connect-ai/allow?authorization_id=${aid}`, siteOrigin(req)),
      303,
    );
    res.cookies.set(CONNECT_COOKIE, aid, {
      httpOnly: true,
      sameSite: "lax",
      secure: process.env.NODE_ENV === "production",
      path: "/",
      maxAge: 15 * 60,
    });
    return res;
  }
  if ((req.headers.get("accept") ?? "").includes("text/html")) {
    return NextResponse.redirect(new URL("/me/ai-assistant", siteOrigin(req)), 303);
  }
  return new NextResponse(null, { status: 405, headers: { allow: "POST" } });
}

export async function POST(req: NextRequest) {
  const auth = req.headers.get("authorization") ?? "";
  const token = /^Bearer\s+([A-Za-z0-9._-]{20,4096})$/i.exec(auth)?.[1];
  if (!token) return unauthorized(req);
  let body: unknown;
  try {
    const text = await req.text();
    if (text.length > MAX_BODY) return rpcError(413, -32600, "Request too large");
    body = JSON.parse(text);
  } catch {
    return rpcError(400, -32700, "Parse error");
  }
  try {
    const server = await serverFor(token, VERSION);
    const reply = await handleBody(server, body);
    if (reply === null) return new NextResponse(null, { status: 202 });
    return NextResponse.json(reply, { headers: { "cache-control": "no-store" } });
  } catch (e) {
    if (e instanceof NeedsSignIn) return unauthorized(req, "invalid_token");
    console.error("connect-ai failed");
    return rpcError(500, -32603, "Something went wrong. Try again.");
  }
}

/** Stateless: there is no session to end. */
export function DELETE() {
  return new NextResponse(null, { status: 405, headers: { allow: "POST" } });
}
