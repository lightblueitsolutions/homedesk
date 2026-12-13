import { formatClockTime, formatShortDate } from "@/core/dates";
import { t } from "@/core/i18n";

/**
 * AI Assistant (standard 6.1 §22): plain-words formatting shared by the connect page, the AI
 * Assistant page in the profile and the AI Assistant rule screen. Pure, no server calls.
 */

/** The product's MCP endpoint, the one link a person pastes into their AI app (§22.1). */
export const CONNECT_PATH = "/connect-ai";

export const AI_REFUSALS = [
  "tenant_off",
  "role_off",
  "user_off",
  "inactive",
  "product_staff",
  "unknown_app",
  "rate_limited",
  "confirm_again",
] as const;
export type AiRefusal = (typeof AI_REFUSALS)[number];

/** §22.2 item 6: every refusal in plain words. Never names another company or any data. */
export function refusalText(r: string | null | undefined): string | null {
  if (!r) return null;
  const key = (AI_REFUSALS as readonly string[]).includes(r) ? r : "inactive";
  return t(`aiAssistant.refusals.${key}`);
}

export interface ActivityFilterValues {
  ai_app?: string;
  from?: string;
  to?: string;
  kind?: string;
  user?: string;
  role?: string;
}

export interface AiConnectionRow {
  id: string;
  ai_app: string;
  connected_at: string;
  last_used_at: string | null;
  actions_7d?: number;
  staff_id?: string;
  user_name?: string | null;
  role_name?: string | null;
}

export interface AiActivityRow {
  id: string;
  at: string;
  staff_id: string | null;
  user_name: string | null;
  role_name: string | null;
  ai_app: string | null;
  kind: string;
  tool: string | null;
  action: string | null;
  changed: boolean;
  result: string;
  reason: string | null;
  record_type: string | null;
  record_id: string | null;
  link: string | null;
}

const ENDED = new Set([
  "own",
  "own_all",
  "own_switch",
  "admin",
  "admin_all",
  "tenant_off",
  "role_off",
  "user_off",
  "signed_out_everywhere",
  "two_factor_reset",
]);

/** The action of one AI Activity row in plain words (§22.6 item 5). */
export function activityText(
  r: Pick<AiActivityRow, "kind" | "reason" | "action" | "tool">,
): string {
  switch (r.kind) {
    case "ai_assistant.connection.connected":
      return t("aiAssistant.activity.connected");
    case "ai_assistant.connection.disconnected":
      return t(`aiAssistant.ended.${ENDED.has(r.reason ?? "") ? r.reason : "other"}`);
    case "ai_assistant.connection.refused":
      return t("aiAssistant.activity.refusedText", {
        reason: refusalText(r.reason) ?? t("aiAssistant.activity.notAllowed"),
      });
    default:
      return r.action ?? r.tool ?? t("aiAssistant.activity.usedTool");
  }
}

/** "13 Dec 2026, 04:12:09 PM" in the company's time zone, or "Not yet". */
export function formatWhen(iso: string | null | undefined, timeZone: string): string {
  if (!iso) return t("aiAssistant.common.notYet");
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return t("aiAssistant.common.notYet");
  return `${formatShortDate(d, timeZone)}, ${formatClockTime(d, timeZone)}`;
}

/** "No AI connected" or "Connected: Claude, ChatGPT" (§22.6 item 1). */
export function statusLine(rows: readonly Pick<AiConnectionRow, "ai_app">[]): string {
  const names = [...new Set(rows.map((r) => r.ai_app))];
  return names.length
    ? t("aiAssistant.common.connectedList", { names: names.join(", ") })
    : t("aiAssistant.common.noneConnected");
}

const DAY = /^\d{4}-\d{2}-\d{2}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The filters of an AI Activity list, from the page address. Anything unexpected is dropped. */
export function filtersFrom(
  sp: Record<string, string | string[] | undefined>,
): ActivityFilterValues {
  const one = (k: string) => {
    const v = sp[k];
    return ((Array.isArray(v) ? v[0] : v) ?? "").slice(0, 80) || undefined;
  };
  const day = (v?: string) => (v && DAY.test(v) ? v : undefined);
  const id = (v?: string) => (v && UUID.test(v) ? v : undefined);
  const kind = one("kind");
  return {
    ai_app: one("ai_app"),
    from: day(one("from")),
    to: day(one("to")),
    kind: kind === "viewed" || kind === "changed" ? kind : undefined,
    user: id(one("user")),
    role: id(one("role")),
  };
}

/** The ai_activity arguments for one list: the person's own (all false) or everyone's. */
export function activityArgs(all: boolean, f: ActivityFilterValues, limit = 200) {
  return {
    p_all: all,
    p_staff: all ? (f.user ?? null) : null,
    p_role: all ? (f.role ?? null) : null,
    p_ai_app: f.ai_app ?? null,
    p_from: f.from ? `${f.from}T00:00:00Z` : null,
    p_to: f.to ? `${f.to}T23:59:59Z` : null,
    p_kind: f.kind ?? null,
    p_limit: limit,
    p_offset: 0,
  };
}

/** The filters as a query string (for Export and View activity links). */
export function filterQuery(f: ActivityFilterValues): string {
  return new URLSearchParams(
    Object.entries(f).filter(([, v]) => typeof v === "string" && v) as [string, string][],
  ).toString();
}

/** One CSV cell, safe from spreadsheet formulas. */
export function csvCell(v: unknown): string {
  const s = String(v ?? "");
  const safe = /^[=+\-@\t\r]/.test(s) ? `'${s}` : s;
  return /[",\n\r]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe;
}
