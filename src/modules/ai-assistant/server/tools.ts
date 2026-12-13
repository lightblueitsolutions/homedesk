import type { SupabaseClient } from "@supabase/supabase-js";
import { isUuid } from "@/modules/jobs/model";
import { newRequestKey } from "@/core/idempotency/key";

/**
 * The AI assistant's tools (standard 6.1 §22.3). Every tool runs as the signed-in person through
 * their AI token: reads go through row level security and the person's own permissions, and the
 * one change goes through the same keyed write the screens use, as that person. Nothing here uses
 * the server key, so the AI can never see or do more than the person can.
 *
 * Changes whose screens go through a server-only door (creating an order, moving it to another
 * stage, money) are not offered yet: that door runs with the server key, which §22.3 does not
 * allow for the AI. They come back when those changes have a door that runs as the person.
 *
 * Each tool also says, in plain words from a fixed template, what it did, for AI Activity (§22.7).
 */

export interface ToolContext {
  /** Acts as the person's AI token: every read and write goes through row level security. */
  db: SupabaseClient;
}

export interface ToolOutcome {
  ok: boolean;
  data: unknown;
  /** One line for AI Activity, from a fixed template (never text the AI app sent). */
  action: string;
  changed: boolean;
  recordType?: string;
  recordId?: string;
  link?: string;
}

type Args = Record<string, unknown>;

export interface Tool {
  name: string;
  title: string;
  description: string;
  inputSchema: Record<string, unknown>;
  readOnly: boolean;
  run: (ctx: ToolContext, args: Args) => Promise<ToolOutcome>;
}

const uuid = { type: "string", format: "uuid" };
const none = { type: "object", properties: {}, additionalProperties: false };
const text = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.trim().length > 0 && v.length <= max ? v.trim() : null;

const MAX_ROWS = 100;

/** Keeps a list short enough for an assistant to read, and says when it was cut. */
function capped<T>(rows: T[]): { rows: T[]; more: boolean } {
  return { rows: rows.slice(0, MAX_ROWS), more: rows.length > MAX_ROWS };
}

const done = (data: unknown, action: string, extra: Partial<ToolOutcome> = {}): ToolOutcome => ({
  ok: true,
  data,
  action,
  changed: false,
  ...extra,
});
const refused = (message: string, action: string): ToolOutcome => ({
  ok: false,
  data: { error: message },
  action,
  changed: false,
});

async function read(db: SupabaseClient, fn: string, args: Args) {
  const { data, error } = await db.rpc(fn, args);
  if (error || data === null || data === undefined) return null;
  return data as unknown;
}

const NOT_SEEN = "Not found, or you may not see it.";

export const TOOLS: Tool[] = [
  {
    name: "whoami",
    title: "Who am I",
    description:
      "The signed-in HomeDesk person this assistant acts for: name, company, role and the branches they work in. Call this first.",
    inputSchema: none,
    readOnly: true,
    run: async ({ db }) => {
      const a = (await read(db, "my_access", {})) as Record<string, unknown> | null;
      if (!a) return refused("Not signed in.", "Viewed who they are");
      const { data: branches } = await db
        .from("branches")
        .select("id, name")
        .eq("is_active", true)
        .order("name");
      return done(
        {
          name: a.full_name,
          username: a.username,
          company: a.company,
          role: a.role_name,
          branches: branches ?? [],
        },
        "Viewed who they are",
      );
    },
  },
  {
    name: "list_workspaces",
    title: "List workspaces and stages",
    description:
      "The company's workspaces (departments or services, such as Installation or Delivery), each with its order stages in order, and the branches. Use the ids with the other tools.",
    inputSchema: none,
    readOnly: true,
    run: async ({ db }) => {
      const [ws, st, br] = await Promise.all([
        db
          .from("workspaces")
          .select("id, display_name, workspace_type, is_pending_leads_on")
          .eq("is_active", true)
          .order("sort_order"),
        db
          .from("workspace_stages")
          .select("id, workspace_id, name, tag, sort_order")
          .eq("is_hidden", false)
          .order("sort_order"),
        db.from("branches").select("id, name").eq("is_active", true).order("name"),
      ]);
      const action = "Viewed the workspaces";
      if (ws.error || st.error || br.error)
        return refused("HomeDesk could not read the workspaces.", action);
      const stages = (st.data ?? []) as Array<Record<string, unknown>>;
      return done(
        {
          workspaces: (ws.data ?? []).map((w: Record<string, unknown>) => ({
            id: w.id,
            name: w.display_name,
            type: w.workspace_type,
            pending_leads: w.is_pending_leads_on,
            stages: stages
              .filter((s) => s.workspace_id === w.id)
              .map((s) => ({ id: s.id, name: s.name, tag: s.tag })),
          })),
          branches: br.data ?? [],
        },
        action,
      );
    },
  },
  {
    name: "list_orders",
    title: "List open orders",
    description:
      "The open orders (jobs) of one workspace, with their stage and timers, as the workspace screen shows them. Optionally only one branch.",
    inputSchema: {
      type: "object",
      properties: { workspace_id: uuid, branch_id: uuid },
      required: ["workspace_id"],
      additionalProperties: false,
    },
    readOnly: true,
    run: async ({ db }, a) => {
      const action = "Viewed the open orders of a workspace";
      if (!isUuid(a.workspace_id))
        return refused("workspace_id is required (see list_workspaces).", action);
      if (a.branch_id !== undefined && !isUuid(a.branch_id))
        return refused("branch_id is not valid.", action);
      const board = (await read(db, "workspace_board", {
        p_workspace_id: a.workspace_id,
        p_branch_id: a.branch_id ?? null,
      })) as { jobs?: unknown[]; stages?: unknown[]; server_time?: string } | null;
      if (!board) return refused(NOT_SEEN, action);
      const { rows, more } = capped(board.jobs ?? []);
      return done(
        { server_time: board.server_time, stages: board.stages, orders: rows, more },
        action,
        { recordType: "workspaces", recordId: a.workspace_id as string },
      );
    },
  },
  {
    name: "get_order",
    title: "Get one order",
    description: "Everything about one order (job): customer, address, stage history and notes.",
    inputSchema: {
      type: "object",
      properties: { job_id: uuid },
      required: ["job_id"],
      additionalProperties: false,
    },
    readOnly: true,
    run: async ({ db }, a) => {
      const action = "Viewed an order";
      if (!isUuid(a.job_id)) return refused("job_id is required.", action);
      const sheet = (await read(db, "job_sheet", { p_job_id: a.job_id })) as Record<
        string,
        unknown
      > | null;
      if (!sheet) return refused(NOT_SEEN, action);
      const job = (sheet.job ?? sheet) as { job_number?: unknown };
      return done(
        sheet,
        typeof job.job_number === "string" ? `Viewed order ${job.job_number}` : action,
        { recordType: "jobs", recordId: a.job_id as string, link: `/jobs/${a.job_id}` },
      );
    },
  },
  {
    name: "find_customers",
    title: "Find customers",
    description:
      "Finds customers by mobile number (any part of it) or by name. Returns up to 20, newest activity first.",
    inputSchema: {
      type: "object",
      properties: { query: { type: "string", minLength: 2, maxLength: 60 } },
      required: ["query"],
      additionalProperties: false,
    },
    readOnly: true,
    run: async ({ db }, a) => {
      const action = "Searched customers";
      const q = text(a.query, 60);
      if (!q || q.length < 2) return refused("Type at least 2 characters.", action);
      const safe = q.replace(/[%_\\,()]/g, "");
      const digits = safe.replace(/\D/g, "");
      let query = db
        .from("customers")
        .select("id, name, mobile, status, last_job_at")
        .order("last_job_at", { ascending: false, nullsFirst: false })
        .limit(20);
      query =
        digits.length >= 3 && digits.length === safe.replace(/[\s+-]/g, "").length
          ? query.ilike("mobile", `%${digits}%`)
          : query.ilike("name", `%${safe}%`);
      const { data, error } = await query;
      if (error) return refused("HomeDesk could not search customers.", action);
      return done({ customers: data ?? [] }, action);
    },
  },
  {
    name: "list_leads",
    title: "List leads",
    description:
      "The person's own sales leads to call. Optional status (open, converted, closed, any) and a search text (name or mobile). Assigning leads and the company-wide lead list stay on the HomeDesk screens.",
    inputSchema: {
      type: "object",
      properties: {
        status: { type: "string", enum: ["open", "converted", "closed", "any"] },
        search: { type: "string", maxLength: 60 },
      },
      additionalProperties: false,
    },
    readOnly: true,
    run: async ({ db }, a) => {
      const action = "Viewed their leads";
      const p: Args = {
        view: "mine",
        status: ["open", "converted", "closed", "any"].includes(a.status as string)
          ? a.status
          : "open",
        limit: MAX_ROWS,
      };
      const search = text(a.search, 60);
      if (search) p.q = search;
      const data = await read(db, "leads_list", { p });
      return data === null ? refused(NOT_SEEN, action) : done(data, action, { link: "/leads" });
    },
  },
  {
    name: "today_board",
    title: "Today's board",
    description: "One branch's day: what is due today, in progress, late and done.",
    inputSchema: {
      type: "object",
      properties: { branch_id: uuid },
      required: ["branch_id"],
      additionalProperties: false,
    },
    readOnly: true,
    run: async ({ db }, a) => {
      const action = "Viewed today's board";
      if (!isUuid(a.branch_id)) return refused("branch_id is required (see whoami).", action);
      const data = await read(db, "today_board", { p_branch_id: a.branch_id });
      return data === null
        ? refused(NOT_SEEN, action)
        : done(data, action, {
            recordType: "branches",
            recordId: a.branch_id as string,
            link: "/today",
          });
    },
  },
  {
    name: "add_customer_note",
    title: "Add a note to a customer",
    description: "Adds a dated note to a customer's record, as the signed-in person.",
    inputSchema: {
      type: "object",
      properties: { customer_id: uuid, note: { type: "string", minLength: 1, maxLength: 2000 } },
      required: ["customer_id", "note"],
      additionalProperties: false,
    },
    readOnly: false,
    run: async ({ db }, a) => {
      const action = "Added a note to a customer";
      const note = text(a.note, 2000);
      if (!isUuid(a.customer_id) || !note)
        return refused("customer_id and note are required.", action);
      const { data: customer } = await db
        .from("customers")
        .select("id, tenant_id")
        .eq("id", a.customer_id)
        .maybeSingle();
      const c = customer as { id: string; tenant_id: string } | null;
      if (!c) return refused("Customer not found, or you may not see them.", action);
      // Through the keyed write as the person, with a new one-time key for this call (DL-2407).
      const { data, error } = await db.rpc("keyed_write", {
        p_table: "customer_notes",
        p_op: "insert",
        p_id: null,
        p_row: { tenant_id: c.tenant_id, customer_id: c.id, body: note },
        p_request_key: newRequestKey(),
      });
      if (error || !data) return refused("HomeDesk did not save the note.", action);
      const saved = data as { id: string; created_at: string };
      return {
        ok: true,
        data: { id: saved.id, created_at: saved.created_at },
        action,
        changed: true,
        recordType: "customers",
        recordId: c.id,
        link: `/customers/${c.id}`,
      };
    },
  },
];

/** The tools as tools/list shows them. */
export function toolDescriptors() {
  return TOOLS.map((tool) => ({
    name: tool.name,
    title: tool.title,
    description: tool.description,
    inputSchema: tool.inputSchema,
    annotations: {
      readOnlyHint: tool.readOnly,
      destructiveHint: false,
      idempotentHint: tool.readOnly,
      openWorldHint: false as const,
    },
  }));
}
