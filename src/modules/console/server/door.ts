import "server-only";
import { createHash, randomBytes } from "node:crypto";
import type { NextRequest } from "next/server";
import { deviceLabel, visitorIp } from "@/core/auth/request";
import { serverKeyClient } from "@/core/auth/supabase";

// The console's four database doors. Tokens, links, backup codes and the Product ID go to the
// database only as SHA-256 values. The password and the emailed code go as typed, because the
// database compares them with their slow (bcrypt) values; like every sign-in of HomeDesk they are
// passed as values of a call, never written into the statement.

export type Out = Record<string, unknown> & { outcome?: string; status?: string };

export class DoorClosed extends Error {}

export const hash = (value: string): string => createHash("sha256").update(value).digest("hex");
export const newToken = (): string => randomBytes(32).toString("base64url");

/** Who is asking: the browser's console token (or none), and where the request comes from. */
export interface Visitor {
  token: string | null;
  ip: string | null;
  device: string;
}

export const SESSION_COOKIE = "__Host-console";
export const SETUP_COOKIE = "__Host-console_setup";

export const visitorOf = (request: NextRequest, cookie = SESSION_COOKIE): Visitor => ({
  token: request.cookies.get(cookie)?.value ?? null,
  ip: visitorIp(request.headers),
  device: deviceLabel(request.headers),
});

async function call(door: string, args: Record<string, unknown>): Promise<Out> {
  const { data, error } = await serverKeyClient().rpc(door, args);
  if (error) {
    // The database's own words may repeat what was typed: only the kind of failure is written down.
    console.error(JSON.stringify({ event: "console.door.failed", door, code: error.code ?? null }));
    throw new DoorClosed();
  }
  return (data ?? {}) as Out;
}

const from = (v: Visitor) => ({
  p_token_hash: v.token ? hash(v.token) : null,
  p_ip: v.ip,
  p_device: v.device,
});

export const auth = (v: Visitor, action: string, args: Record<string, unknown> = {}) =>
  call("console_auth", { p_action: action, ...from(v), p_args: args });

export const read = (v: Visitor, what: string, args: Record<string, unknown> = {}) =>
  call("console_read", { ...from(v), p_what: what, p_args: args });

export const act = (
  v: Visitor,
  action: string,
  org: string | null,
  values: Record<string, unknown>,
) => call("console_action", { ...from(v), p_action: action, p_org: org, p_values: values });

export const outbox = (action: string, id: string | null = null, linkHash: string | null = null) =>
  call("console_outbox", { p_action: action, p_id: id, p_link_hash: linkHash });
