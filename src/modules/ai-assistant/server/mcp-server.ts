import "server-only";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { supabasePublishableKey, supabaseUrl } from "@/core/auth/config";
import { sessionIdOf } from "@/core/auth/jwt";
import { maskPhonesIn } from "@/core/phone/mask";
import { textResult, type Server, type ToolResult } from "../lib/protocol";
import { TOOLS, toolDescriptors } from "./tools";

/** The token is not, or no longer, good: the AI app must sign in again (HTTP 401). */
export class NeedsSignIn extends Error {}

const INSTRUCTIONS =
  "HomeDesk runs orders, field visits and customers for home-service companies. Tools act as the " +
  "signed-in person, with exactly their role's permissions, and everything is recorded under their " +
  "name. Call whoami first.";

const RATE_LIMITED = "Too many requests in a short time. Wait a minute and try again.";
const FAILED = "Something went wrong. Try again.";

function claimsOf(token: string): { sub?: unknown; client_id?: unknown } {
  try {
    return JSON.parse(Buffer.from(token.split(".")[1] ?? "", "base64url").toString("utf8"));
  } catch {
    return {};
  }
}

/** A client that acts as the AI token: every statement goes through row level security. */
function asToken(token: string): SupabaseClient {
  return createClient(supabaseUrl(), supabasePublishableKey(), {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
}

/**
 * Builds the MCP server for one request from the AI app's bearer token (standard 6.1 §22.1).
 * The token must be valid (Supabase Auth checks it) and issued to an AI app (`client_id`); a
 * browser sign-in token is refused here. The database's AI gate decides the rest on every
 * statement: a switch turned Off or a disconnect stops the very next call.
 */
export async function serverFor(token: string, version: string): Promise<Server> {
  const db = asToken(token);
  const { data, error } = await db.auth.getUser(token);
  const claims = claimsOf(token);
  if (
    error ||
    !data.user ||
    claims.sub !== data.user.id ||
    typeof claims.client_id !== "string" ||
    !sessionIdOf(token)
  )
    throw new NeedsSignIn();
  const { data: who } = await db.rpc("my_access");
  if (!who || (who as { kind?: string }).kind !== "staff") throw new NeedsSignIn();

  return {
    name: "HomeDesk",
    version,
    instructions: INSTRUCTIONS,
    listTools: toolDescriptors,
    callTool: async (name, args): Promise<ToolResult> => {
      const begin = await db.rpc("ai_tool_begin");
      if (begin.error) {
        const hint = (begin.error as { hint?: string }).hint;
        if (hint === "ai_rate_limited") return textResult(RATE_LIMITED, undefined, true);
        throw new NeedsSignIn();
      }
      const tool = TOOLS.find((x) => x.name === name);
      if (!tool) return textResult(FAILED, undefined, true);
      const out = await tool.run({ db }, args);
      // The company's "Hide phone numbers" switch holds here too (DL-5247). When the setting
      // cannot be read, numbers are hidden: a missing answer never shows more.
      const setting = db.from("tenant_settings").select("mask_phones").maybeSingle();
      const log = db.rpc("ai_tool_log", {
        p_tool: name,
        p_action: out.action.slice(0, 200),
        p_changed: out.changed,
        p_result: out.ok ? "done" : "refused",
        p_record_type: out.recordType ?? null,
        p_record_id: out.recordId ?? null,
        p_link: out.link ?? null,
      });
      const [read] = await Promise.all([setting, log]);
      const hide = read.data?.mask_phones !== false;
      const data = hide ? maskPhonesIn(out.data) : out.data;
      const body = (data ?? {}) as Record<string, unknown>;
      return textResult(JSON.stringify(data), Array.isArray(data) ? { rows: data } : body, !out.ok);
    },
  };
}
