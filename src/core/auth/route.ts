import "server-only";
import { NextResponse } from "next/server";
import { deviceLabel, isSameOrigin, visitorIp, visitorPlace } from "./request";
import { signInAttempts } from "./throttle";

/** Reply with a small JSON body. Never echoes what was sent. */
export function reply(body: Record<string, unknown>, status = 200) {
  return NextResponse.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

/**
 * Reads a state-changing request: refuses other websites, oversized bodies and bad JSON.
 * Returns the parsed body and the verified visitor. signInAttempt: the route checks a password or
 * code, so the visitor's address is held to the per-minute limit first (throttle.ts).
 */
export async function readRequest(
  request: Request,
  options: { signInAttempt?: boolean } = {},
): Promise<
  | {
      ok: true;
      body: Record<string, unknown>;
      visitor: { ip: string | null; device: string; place: string | null };
    }
  | { ok: false; response: NextResponse }
> {
  if (!isSameOrigin(request)) return { ok: false, response: reply({ error: "forbidden" }, 403) };
  const ip = visitorIp(request.headers);
  if (options.signInAttempt && !signInAttempts.allow(ip))
    return { ok: false, response: reply({ error: "address_blocked" }, 429) };
  const text = await request.text();
  if (text.length > 4096) return { ok: false, response: reply({ error: "too_large" }, 413) };
  let body: unknown = {};
  if (text) {
    try {
      body = JSON.parse(text);
    } catch {
      return { ok: false, response: reply({ error: "bad_request" }, 400) };
    }
  }
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    return { ok: false, response: reply({ error: "bad_request" }, 400) };
  }
  return {
    ok: true,
    body: body as Record<string, unknown>,
    visitor: { ip, device: deviceLabel(request.headers), place: visitorPlace(request.headers) },
  };
}

export function str(v: unknown, max = 200): string | null {
  return typeof v === "string" && v.length <= max ? v : null;
}

export function isUuid(v: unknown): v is string {
  return (
    typeof v === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v)
  );
}
