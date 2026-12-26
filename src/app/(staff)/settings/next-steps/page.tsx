import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { moduleOn } from "@/core/auth/company-plan";
import { userClient } from "@/core/auth/supabase";
import { leaveSetting } from "@/modules/settings/server/frame";
import { saveMustAnswer, saveRule } from "@/modules/next-steps/server/actions";
import { loadRules } from "@/modules/next-steps/server/data";
import { NextStepRulesScreen } from "@/modules/next-steps/ui/NextStepRulesScreen";

export const metadata: Metadata = {
  title: `${t("nextSteps.settings.title")} · ${t("shell.product.name")}`,
};

/** What staff are asked to suggest after an order, for each workspace: the Owner only. */
export default async function NextStepsSettingsPage() {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/settings/next-steps");
  const [recurring, leads] = await Promise.all([moduleOn("recurring_orders"), moduleOn("leads")]);
  const page = await loadRules(await userClient(), me.tenantId, { recurring, leads });
  if (!page) notFound();
  return <NextStepRulesScreen page={page} actions={{ saveRule, saveMustAnswer }} />;
}
