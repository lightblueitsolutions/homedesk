import { NextResponse } from "next/server";
import { siteOrigin } from "@/core/auth/request";

// Replies for the AI connector's public addresses. Assistants call these from their own servers
// (and some tools from a browser page), so they answer any origin; none of them reads a cookie,
// so this opens nothing that a signed-in browser could be tricked into.
export const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "Authorization, Content-Type, Mcp-Protocol-Version, Mcp-Session-Id",
  "Access-Control-Expose-Headers": "WWW-Authenticate, Mcp-Session-Id",
  "Access-Control-Max-Age": "600",
};

export function aiJson(body: unknown, status = 200, extra: Record<string, string> = {}) {
  return NextResponse.json(body, {
    status,
    headers: { "Cache-Control": "no-store", ...corsHeaders, ...extra },
  });
}

export function preflight() {
  return new NextResponse(null, { status: 204, headers: corsHeaders });
}

/** The address of this HomeDesk site, as assistants must see it (configured address first). */
export function originOf(request: Request): string {
  return siteOrigin(request);
}

/** Reads a small body as JSON or as a web form; null when it is not one. */
export async function readBody(
  request: Request,
  max = 16_384,
): Promise<Record<string, unknown> | null> {
  const text = await request.text();
  if (text.length > max) return null;
  const type = request.headers.get("content-type") ?? "";
  if (type.includes("application/x-www-form-urlencoded")) {
    return Object.fromEntries(new URLSearchParams(text).entries());
  }
  try {
    const v = JSON.parse(text) as unknown;
    return v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}
