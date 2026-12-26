import { t } from "@/core/i18n";
import type { HasId, Row, SettingsRepository, SettingsTable } from "./repository";
import { badPlaceholder, MAX_CUSTOM_FIELDS, MAX_QUICK_ENTRY_BUTTONS } from "../validation";

type Store = Record<SettingsTable, Row[]>;

let counter = 0;
const uid = () => `dev-${(++counter).toString(36)}-${Math.random().toString(36).slice(2, 8)}`;

/**
 * An in-browser stand-in used only on development and preview builds, so the screens can be tried
 * before the sign-in module connects them to the database. Its sample rows are neutral. It repeats
 * the main database rules so the screens behave the same; the database remains the real check.
 */
export function createMemorySettingsRepository(seed?: Partial<Store>): SettingsRepository {
  const store: Store = {
    workspaces: [],
    workspace_stages: [],
    workspace_custom_fields: [],
    quick_entry_buttons: [],
    quick_entry_button_branches: [],
    transport_options: [],
    vehicles: [],
    vehicle_branches: [],
    external_drivers: [],
    external_driver_branches: [],
    message_templates: [],
    workspace_upload_rules: [],
    branches: [],
    branch_workspaces: [],
    ...seed,
  };

  const fail = (m: string): never => {
    throw new Error(m);
  };

  return {
    async list<R extends HasId>(table: SettingsTable, filter: Record<string, string> = {}) {
      return store[table]
        .filter((r) => Object.entries(filter).every(([k, v]) => r[k] === v))
        .map((r) => ({ ...r })) as R[];
    },
    async insert<R extends HasId>(table: SettingsTable, row: Record<string, unknown>) {
      const ws = row.workspace_id as string | undefined;
      if (
        table === "workspace_custom_fields" &&
        row.is_active !== false &&
        store[table].filter((r) => r.workspace_id === ws && r.is_active).length >= MAX_CUSTOM_FIELDS
      )
        fail("A workspace can have at most 15 custom fields switched on.");
      if (
        table === "quick_entry_buttons" &&
        row.is_active !== false &&
        store[table].filter((r) => r.workspace_id === ws && r.is_active).length >=
          MAX_QUICK_ENTRY_BUTTONS
      )
        fail("A workspace can have at most 3 Quick Entry buttons switched on.");
      if (
        table === "message_templates" &&
        badPlaceholder(String(row.message_text ?? ""), String(row.when_used))
      )
        fail("Unknown placeholder.");
      if (table === "workspace_upload_rules") fail("Upload rules are made with their workspace.");
      if (table === "workspaces") sameWorkspace(store.workspaces, row, null);
      const created = {
        is_active: true,
        sort_order: 0,
        ...(table === "workspaces" ? workspaceRuleDefaults : {}),
        ...row,
        id: uid(),
      } as Row;
      store[table].push(created);
      // Like the database: every new workspace gets its two upload rules, switched off.
      if (table === "workspaces") store.workspace_upload_rules.push(...uploadRulesFor(created.id));
      return { ...created } as R;
    },
    async update<R extends HasId>(
      table: SettingsTable,
      id: string,
      patch: Record<string, unknown>,
    ) {
      const row = store[table].find((r) => r.id === id) ?? fail("Not found.");
      if (table === "workspaces") {
        sameWorkspace(store.workspaces, patch, id);
        // Like the database (DL-430): type and prefix are fixed once the workspace has a job.
        if (
          row.has_jobs &&
          patch.workspace_type !== undefined &&
          patch.workspace_type !== row.workspace_type
        )
          fail("The workspace type cannot change once a job exists.");
        if (
          row.has_jobs &&
          patch.job_number_prefix !== undefined &&
          patch.job_number_prefix !== row.job_number_prefix
        )
          fail("The job number prefix cannot change once the workspace has a job.");
      }
      if (
        table === "workspace_stages" &&
        ["new", "completed", "cancelled"].includes(String(row.tag)) &&
        patch.is_hidden
      )
        fail("This stage cannot be hidden.");
      // Like the database (DL-1901): the payment stage cannot be hidden.
      if (
        table === "workspace_stages" &&
        patch.is_hidden &&
        store.workspaces.some((w) => w.payment_collect_stage_id === id)
      )
        fail("Payment is collected at this stage. Choose another payment stage first.");
      if (
        table === "message_templates" &&
        typeof patch.message_text === "string" &&
        badPlaceholder(
          patch.message_text,
          String(patch.when_used ?? store.message_templates.find((r) => r.id === id)?.when_used),
        )
      )
        fail("Unknown placeholder.");
      if (
        table === "workspace_upload_rules" &&
        typeof patch.required_before_stage_id === "string"
      ) {
        const st = store.workspace_stages.find((x) => x.id === patch.required_before_stage_id);
        if (
          !st ||
          st.workspace_id !== row.workspace_id ||
          ["new", "cancelled"].includes(String(st.tag))
        )
          fail("Choose a stage after New.");
      }
      if (table === "workspace_upload_rules") {
        // Like the database's checks (DL-409): 1 to 10 files, 1 to 5 MB a file.
        const n = (v: unknown, lo: number, hi: number) =>
          v === undefined || (Number.isInteger(v) && (v as number) >= lo && (v as number) <= hi);
        if (!n(patch.max_files, 1, 10)) fail("Choose 1 to 10 files.");
        if (!n(patch.max_file_mb, 1, 5)) fail("Choose 1 to 5 MB.");
      }
      Object.assign(row, patch);
      return { ...row } as R;
    },
    async reorderStages(workspaceId, stageIds) {
      stageIds.forEach((id, i) => {
        const s = store.workspace_stages.find((r) => r.id === id && r.workspace_id === workspaceId);
        if (s) s.sort_order = (i + 1) * 10;
      });
    },
    async setPaymentDefaultAll(isAdvance) {
      for (const w of store.workspaces) w.is_advance_payment_default = isAdvance;
    },
  };
}

/** The payment and job rules a new workspace starts with: today's behaviour (DL-1901 to DL-1904). */
const workspaceRuleDefaults = {
  payment_collect_stage_id: null,
  completion_rule: "company",
  is_field_payment_allowed: true,
  pending_auto_cancel_at: null,
  is_advance_hold_dispatch: false,
  proof_of_delivery: "none",
  is_team_allowed: true,
  is_lead_worker_used: false,
  lead_worker_share_percent: 50,
  team_split: "equal",
};

/** Like the database: workspace names (any case) and prefixes are unique within the company. */
function sameWorkspace(rows: Row[], change: Record<string, unknown>, id: string | null): void {
  const others = rows.filter((r) => r.id !== id);
  const name = typeof change.display_name === "string" ? change.display_name.trim() : null;
  if (name !== null) {
    change.display_name = name;
    if (others.some((r) => String(r.display_name).toLowerCase() === name.toLowerCase()))
      throw new Error(t("settings.errors.duplicate"));
  }
  if (
    typeof change.job_number_prefix === "string" &&
    others.some((r) => r.job_number_prefix === change.job_number_prefix)
  )
    throw new Error(t("settings.errors.duplicate"));
}

/** The two switched-off upload rules of a workspace (the database adds the same, DL-400). */
function uploadRulesFor(workspaceId: string): Row[] {
  return (["one_off", "recurring"] as const).map((k) => ({
    id: `${workspaceId}-upload-${k}`,
    workspace_id: workspaceId,
    order_kind: k,
    is_on: false,
    is_mandatory: false,
    file_kind: "photo",
    required_before_stage_id: null,
    instruction: null,
    max_files: 3,
    max_file_mb: 5,
  }));
}

/** Neutral sample data for development and previews. No industry words, no real tenant. */
export function sampleSettingsStore(): Partial<Store> {
  const branches = [
    { id: "b1", name: "Main branch", is_active: true },
    { id: "b2", name: "Second branch", is_active: true },
  ];
  const mk = (ws: string, name: string, tag: string, sort: number, colour: string) => ({
    id: `${ws}-${tag}-${sort}`,
    workspace_id: ws,
    name,
    tag,
    colour,
    sort_order: sort,
    is_hidden: false,
  });
  const workspaces = [
    {
      id: "w1",
      display_name: "Deliveries",
      workspace_type: "product_delivery",
      job_number_prefix: "DL",
      is_verification_required: false,
      is_pending_leads_on: true,
      is_pending_reminder_on: true,
      pending_reminder_minutes: 10,
      is_pending_sound_on: true,
      pending_sound: "chime",
      pending_sound_volume: 80,
      is_active: true,
      sort_order: 1,
      has_jobs: true,
      ...workspaceRuleDefaults,
    },
    {
      id: "w2",
      display_name: "Home visits",
      workspace_type: "service",
      job_number_prefix: "HV",
      is_verification_required: false,
      is_pending_leads_on: false,
      is_pending_reminder_on: true,
      pending_reminder_minutes: 10,
      is_pending_sound_on: true,
      pending_sound: "chime",
      pending_sound_volume: 80,
      is_active: true,
      sort_order: 2,
      ...workspaceRuleDefaults,
    },
  ];
  const stages = workspaces.flatMap((w) => [
    mk(w.id, "New", "new", 0, "blue"),
    mk(w.id, "Ready", "ready", 10, "teal"),
    mk(w.id, "Dispatched", "dispatched", 20, "purple"),
    mk(
      w.id,
      w.workspace_type === "service" ? "Started" : "Out for delivery",
      "in_progress",
      30,
      "amber",
    ),
    mk(w.id, "Completed", "completed", 999999, "green"),
    mk(w.id, "Cancelled", "cancelled", 1000000, "red"),
  ]);
  const transport_options = [
    ["Own bike", false, false],
    ["Company vehicle", true, false],
    ["Cab", false, false],
    ["Public transport", false, false],
    ["External driver", false, true],
  ].map(([name, d, e], i) => ({
    id: `t${i}`,
    name,
    needs_driver: d,
    is_external: e,
    is_active: true,
    sort_order: (i + 1) * 10,
  }));
  const message_templates = workspaces.flatMap((w) =>
    (
      [
        ["Job received", "job_received", "Hello {customer name}, we received {job number}."],
        [
          "Dispatched with tracking link",
          "dispatched_tracking",
          "{staff name} is on the way. Track: {tracking link}",
        ],
        [
          "Completed with rating link",
          "completed_rating",
          "{job number} is complete. Rate us: {rating link}",
        ],
        [
          "Recurring order confirmed",
          "plan_confirmed",
          "Hello {customer name}, your order repeats {how often} until {end date}.",
        ],
      ] as const
    ).map(([name, when, text]) => ({
      id: `${w.id}-${when}`,
      workspace_id: w.id,
      name,
      when_used: when,
      message_text: text,
      is_active: true,
    })),
  );
  return {
    branches,
    // Every branch offers every workspace, until a test says otherwise.
    branch_workspaces: branches.flatMap((b) =>
      workspaces.map((w) => ({
        id: `bw-${b.id}-${w.id}`,
        branch_id: b.id,
        workspace_id: w.id,
        is_enabled: true,
      })),
    ),
    workspaces,
    workspace_stages: stages,
    transport_options,
    message_templates,
    workspace_upload_rules: workspaces.flatMap((w) => uploadRulesFor(w.id)),
  } as unknown as Partial<Store>;
}
