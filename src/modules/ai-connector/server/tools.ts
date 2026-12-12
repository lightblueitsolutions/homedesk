import type { SupabaseClient } from "@supabase/supabase-js";
import { ORDER_SOURCES, isUuid } from "@/modules/jobs/model";
import { newRequestKey } from "@/core/idempotency/key";
import { PRODUCT_NAME } from "@/core/config/product";

// The AI connector's tools (DL-1009). A fixed, short list: reads, and three safe changes. Each one
// does exactly what the person's own screens do: reads run as the person's AI session through row
// level security, and changes go through the same server door (jobs_action) the screens use, as
// that session. The database refuses anything outside the AI allow-list (DL-1005) whatever this
// file says. No money, no cancelling, no deletes, no settings in this version.

export interface ToolContext {
  /** Acts as the AI session: every read goes through row level security. */
  db: SupabaseClient;
  /** One change through a screens' server door, as the AI session, with the caller's address. */
  door: (fn: "jobs_action", action: string, args: Record<string, unknown>) => Promise<DoorResult>;
}

export type DoorResult = { ok: true; data: unknown } | { ok: false; message: string };

export interface ToolResult {
  ok: boolean;
  data: unknown;
}

type Args = Record<string, unknown>;

export interface Tool {
  name: string;
  title: string;
  description: string;
  inputSchema: Record<string, unknown>;
  readOnly: boolean;
  run: (ctx: ToolContext, args: Args) => Promise<ToolResult>;
}

const uuid = { type: "string", format: "uuid" };
const ok = (data: unknown): ToolResult => ({ ok: true, data });
const fail = (message: string): ToolResult => ({ ok: false, data: { error: message } });
const text = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.trim().length > 0 && v.length <= max ? v.trim() : null;
const isDate = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);

async function rpc(db: SupabaseClient, fn: string, args: Args): Promise<ToolResult> {
  const { data, error } = await db.rpc(fn, args);
  if (error)
    return fail(`${PRODUCT_NAME} could not read this. It may not exist or you may not see it.`);
  if (data === null || data === undefined) return fail("Not found, or you may not see it.");
  return ok(data);
}

const MAX_ROWS = 100;

/** Keeps a list short enough for an assistant to read, and says when it was cut. */
function capped<T>(rows: T[]): { rows: T[]; more: boolean } {
  return { rows: rows.slice(0, MAX_ROWS), more: rows.length > MAX_ROWS };
}

export const TOOLS: Tool[] = [
  {
    name: "whoami",
    title: "Who am I",
    description: `The signed-in ${PRODUCT_NAME} person this assistant acts for: name, company, role and the branches they work in. Call this first.`,
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
    readOnly: true,
    run: async ({ db }) => {
      const { data, error } = await db.rpc("my_access");
      if (error || !data) return fail("Not signed in.");
      const a = data as Record<string, unknown>;
      const { data: branches } = await db
        .from("branches")
        .select("id, name")
        .eq("is_active", true)
        .order("name");
      return ok({
        name: a.full_name,
        username: a.username,
        company: a.company,
        role: a.role_name,
        is_owner: a.is_owner,
        branches: branches ?? [],
      });
    },
  },
  {
    name: "list_workspaces",
    title: "List workspaces and stages",
    description:
      "The company's workspaces (departments or services, such as Installation or Delivery), each with its order stages in order, and the branches. Use the ids with the other tools.",
    inputSchema: { type: "object", properties: {}, additionalProperties: false },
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
      if (ws.error || st.error || br.error)
        return fail(`${PRODUCT_NAME} could not read the workspaces.`);
      const stages = (st.data ?? []) as Array<Record<string, unknown>>;
      return ok({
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
      });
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
      if (!isUuid(a.workspace_id)) return fail("workspace_id is required (see list_workspaces).");
      if (a.branch_id !== undefined && !isUuid(a.branch_id)) return fail("branch_id is not valid.");
      const r = await rpc(db, "workspace_board", {
        p_workspace_id: a.workspace_id,
        p_branch_id: a.branch_id ?? null,
      });
      if (!r.ok) return r;
      const board = r.data as { jobs?: unknown[]; stages?: unknown[]; server_time?: string };
      const { rows, more } = capped(board.jobs ?? []);
      return ok({ server_time: board.server_time, stages: board.stages, orders: rows, more });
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
    run: async ({ db }, a) =>
      isUuid(a.job_id) ? rpc(db, "job_sheet", { p_job_id: a.job_id }) : fail("job_id is required."),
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
      const q = text(a.query, 60);
      if (!q || q.length < 2) return fail("Type at least 2 characters.");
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
      if (error) return fail(`${PRODUCT_NAME} could not search customers.`);
      return ok({ customers: data ?? [] });
    },
  },
  {
    name: "list_leads",
    title: "List leads",
    description: `The person's own sales leads to call. Optional status (open, converted, closed, any) and a search text (name or mobile). Assigning leads and the company-wide lead list stay on the ${PRODUCT_NAME} screens.`,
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
      const p: Args = {
        view: "mine",
        status: ["open", "converted", "closed", "any"].includes(a.status as string)
          ? a.status
          : "open",
        limit: MAX_ROWS,
      };
      const search = text(a.search, 60);
      if (search) p.q = search;
      return rpc(db, "leads_list", { p });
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
    run: async ({ db }, a) =>
      isUuid(a.branch_id)
        ? rpc(db, "today_board", { p_branch_id: a.branch_id })
        : fail("branch_id is required (see whoami)."),
  },
  {
    name: "create_first_entry",
    title: "Create a first entry",
    description: `Creates a new order (first entry) for a customer, exactly like the First entry screen: branch, one or more workspaces, the customer's mobile and name, what is needed, and either a saved address id or a typed address with pin code. ${PRODUCT_NAME} refuses a duplicate open order for the same number unless duplicate_reason is given.`,
    inputSchema: {
      type: "object",
      properties: {
        branch_id: uuid,
        workspace_ids: { type: "array", items: uuid, minItems: 1, maxItems: 10 },
        mobile: { type: "string", maxLength: 20 },
        customer_name: { type: "string", maxLength: 120 },
        needs_text: { type: "string", minLength: 1, maxLength: 2000 },
        address_id: uuid,
        address_text: { type: "string", maxLength: 500 },
        pin_code: { type: "string", maxLength: 10 },
        landmark: { type: "string", maxLength: 120 },
        requested_on: { type: "string", format: "date" },
        requested_window: { type: "string", maxLength: 80 },
        order_source: { type: "string", enum: [...ORDER_SOURCES] },
        duplicate_reason: { type: "string", maxLength: 300 },
      },
      required: ["branch_id", "workspace_ids", "mobile", "needs_text"],
      additionalProperties: false,
    },
    readOnly: false,
    run: async ({ door }, a) => {
      if (!isUuid(a.branch_id)) return fail("branch_id is required.");
      if (
        !Array.isArray(a.workspace_ids) ||
        a.workspace_ids.length < 1 ||
        a.workspace_ids.length > 10 ||
        !a.workspace_ids.every(isUuid)
      )
        return fail("workspace_ids must list 1 to 10 workspace ids.");
      const mobile = text(a.mobile, 20);
      const needs = text(a.needs_text, 2000);
      if (!mobile) return fail("mobile is required.");
      if (!needs) return fail("needs_text is required.");
      if (a.address_id !== undefined && !isUuid(a.address_id))
        return fail("address_id is not valid.");
      if (a.requested_on !== undefined && !isDate(a.requested_on))
        return fail("requested_on must be a date like 2026-12-01.");
      const source =
        typeof a.order_source === "string" &&
        (ORDER_SOURCES as readonly string[]).includes(a.order_source)
          ? a.order_source
          : "other";
      const addressText = text(a.address_text, 500);
      const newAddress =
        !a.address_id && addressText
          ? {
              label: "home",
              label_text: null,
              address_text: addressText,
              map_link: null,
              landmark: text(a.landmark, 120),
              pin_code: text(a.pin_code, 10),
            }
          : null;
      const r = await door("jobs_action", "create_first_entry", {
        entry: {
          branch_id: a.branch_id,
          workspace_ids: a.workspace_ids,
          mobile,
          is_number_pending: false,
          customer_name: text(a.customer_name, 120),
          address_id: a.address_id ?? null,
          new_address: newAddress,
          is_at_customer_home: true,
          order_source: source,
          requested_on: a.requested_on ?? null,
          requested_window: text(a.requested_window, 80),
          needs_text: needs,
          is_deferred: false,
          duplicate_reason: text(a.duplicate_reason, 300),
          location_kind: newAddress || a.address_id ? "typed" : "none",
          location_link: null,
        },
      });
      return r.ok ? ok(r.data) : fail(r.message);
    },
  },
  {
    name: "move_order_stage",
    title: "Move an order to another stage",
    description: `Moves an order to another stage of its workspace (see list_workspaces for stage ids), with the same rules as the screen. Completing and cancelling an order are not possible here: the person does those on the ${PRODUCT_NAME} screen.`,
    inputSchema: {
      type: "object",
      properties: { job_id: uuid, stage_id: uuid, reason: { type: "string", maxLength: 300 } },
      required: ["job_id", "stage_id"],
      additionalProperties: false,
    },
    readOnly: false,
    run: async ({ door }, a) => {
      if (!isUuid(a.job_id) || !isUuid(a.stage_id))
        return fail("job_id and stage_id are required.");
      const r = await door("jobs_action", "move_job_stage", {
        job_id: a.job_id,
        stage_id: a.stage_id,
        reason_text: text(a.reason, 300),
      });
      return r.ok ? ok({ moved: true }) : fail(r.message);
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
      const note = text(a.note, 2000);
      if (!isUuid(a.customer_id) || !note) return fail("customer_id and note are required.");
      const { data: customer } = await db
        .from("customers")
        .select("id, tenant_id")
        .eq("id", a.customer_id)
        .maybeSingle();
      const c = customer as { id: string; tenant_id: string } | null;
      if (!c) return fail("Customer not found, or you may not see them.");
      // Through the keyed door as the person, with a new one-time key for this call (DL-2407).
      const { data, error } = await db.rpc("keyed_write", {
        p_table: "customer_notes",
        p_op: "insert",
        p_id: null,
        p_row: { tenant_id: c.tenant_id, customer_id: c.id, body: note },
        p_request_key: newRequestKey(),
      });
      if (error || !data) return fail(`${PRODUCT_NAME} did not save the note.`);
      const saved = data as { id: string; created_at: string };
      return ok({ id: saved.id, created_at: saved.created_at });
    },
  },
];
