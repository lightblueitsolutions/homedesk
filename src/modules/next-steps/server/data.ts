import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { About, DeclinedList, NextSteps, Rule, RulesPage } from "../model";

// Reads of the next-step helper. All run as the signed-in person: the database decides which
// suggestions they get and which refusals they see.

export async function loadNextSteps(db: SupabaseClient, about: About): Promise<NextSteps | null> {
  const { data, error } = await db.rpc("next_steps", {
    p: "jobId" in about ? { job_id: about.jobId } : { plan_id: about.planId },
  });
  return error ? null : ((data as NextSteps | null) ?? null);
}

export async function loadDeclined(
  db: SupabaseClient,
  f: { branchId?: string; workspaceId?: string; search?: string; page?: number },
): Promise<DeclinedList | null> {
  const { data, error } = await db.rpc("next_step_declined", {
    p: {
      branch_id: f.branchId || null,
      workspace_id: f.workspaceId || null,
      search: f.search ?? "",
      page: f.page ?? 1,
    },
  });
  return error ? null : ((data as DeclinedList | null) ?? null);
}

type WorkspaceRow = {
  id: string;
  display_name: string;
  is_active: boolean;
  is_next_step_compulsory: boolean;
};

/** Everything the Owner's page shows; null when a part of it could not be read. */
export async function loadRules(
  db: SupabaseClient,
  tenantId: string,
  modules: RulesPage["modules"],
): Promise<RulesPage | null> {
  const [rules, workspaces, templates] = await Promise.all([
    db
      .from("next_step_rules")
      .select(
        "id, workspace_id, name, shown_after, suggestion_text, action, action_workspace_id, action_template_id, is_only_without_active_plan, is_active",
      )
      .eq("tenant_id", tenantId)
      .order("sort_order")
      .order("created_at"),
    db
      .from("workspaces")
      .select("id, display_name, is_active, is_next_step_compulsory")
      .eq("tenant_id", tenantId)
      .order("sort_order")
      .order("display_name"),
    db
      .from("message_templates")
      .select("id, name, workspace_id")
      .eq("tenant_id", tenantId)
      .eq("when_used", "custom")
      .eq("is_active", true)
      .order("name"),
  ]);
  if (rules.error || workspaces.error || templates.error) return null;
  return {
    rules: rules.data as Rule[],
    workspaces: (workspaces.data as WorkspaceRow[]).map((w) => ({
      id: w.id,
      name: w.display_name,
      is_active: w.is_active,
      must_answer: w.is_next_step_compulsory,
    })),
    templates: templates.data as RulesPage["templates"],
    modules,
  };
}
