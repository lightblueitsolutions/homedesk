import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { t } from "@/core/i18n";
import { parseSetup, type SetupFact, type SetupState } from "../model";

/** The company's wizard progress, read as the signed-in person (their own company only). */
export async function loadSetup(db: SupabaseClient, tenantId: string): Promise<SetupState> {
  const r = await db
    .from("tenant_setup")
    .select("done_steps, skipped_steps, finished_at")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  return parseSetup(r.error ? null : r.data);
}

/** Whether a company that has started shows the steps again (DL-5867). */
export async function loadSetupShown(db: SupabaseClient, tenantId: string): Promise<boolean> {
  const { data } = await db
    .from("tenant_settings")
    .select("is_setup_shown")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  return data?.is_setup_shown === true;
}

const SHOWN = 4;
/** Up to four names, then how many more. */
export function namesOf(names: string[]): string {
  if (!names.length) return t("setup.facts.none");
  const shown = names.slice(0, SHOWN).join(", ");
  return names.length > SHOWN
    ? t("setup.facts.more", { names: shown, n: names.length - SHOWN })
    : shown;
}

/** What the company has now for every step, for the summary (DL-6423). Read as the signed-in person. */
export async function loadSetupFacts(db: SupabaseClient, tenantId: string): Promise<SetupFact[]> {
  const active = async (table: string, column: string, order: string) => {
    const r = await db
      .from(table)
      .select(column)
      .eq("tenant_id", tenantId)
      .eq("is_active", true)
      .order(order);
    return ((r.data ?? []) as unknown as Record<string, string>[]).map((x) => x[column] ?? "");
  };
  const [company, label, branches, workspaces, modes, travel, vehicles, people, messages, rules] =
    await Promise.all([
      db.from("tenants").select("display_name, legal_name").eq("id", tenantId).maybeSingle(),
      db
        .from("tenant_settings")
        .select("customer_label_singular")
        .eq("tenant_id", tenantId)
        .maybeSingle(),
      active("branches", "name", "name"),
      active("workspaces", "display_name", "sort_order"),
      active("payment_modes", "name", "sort_order"),
      active("transport_options", "name", "sort_order"),
      active("vehicles", "name", "name"),
      db
        .from("staff_profiles")
        .select("id", { count: "exact", head: true })
        .eq("tenant_id", tenantId)
        .is("disabled_at", null),
      active("message_templates", "name", "name"),
      active("incentive_rules", "rule_name", "rule_name"),
    ]);
  return [
    {
      step: "company",
      text: t("setup.facts.company", {
        name: company.data?.display_name ?? company.data?.legal_name ?? "",
        label: label.data?.customer_label_singular ?? "",
      }),
    },
    { step: "branch", text: namesOf(branches) },
    { step: "workspaces", text: namesOf(workspaces) },
    { step: "payment_modes", text: namesOf(modes) },
    {
      step: "transport",
      text: t("setup.facts.transport", { names: namesOf(travel), n: vehicles.length }),
    },
    { step: "staff", text: t("setup.facts.staff", { n: people.count ?? 0 }) },
    { step: "templates", text: t("setup.facts.templates", { n: messages.length }) },
    { step: "incentive", text: namesOf(rules) },
  ];
}
