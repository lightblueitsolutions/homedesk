import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import Link from "next/link";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";

import { userClient } from "@/core/auth/supabase";
import { CalculatorSwitch } from "@/modules/incentive-calculator/components/CalculatorSwitch";
import { saveCalculatorSwitch } from "@/app/(staff)/earnings/calculator/actions";

export const metadata: Metadata = {
  title: `${t("incentiveCalculator.settings.title")} · ${t("shell.product.name")}`,
};

/** The incentive calculator switch. Rule managers see it; only the Owner changes it (DL-1110). */
export default async function IncentiveCalculatorSettingsPage() {
  const me = await requireSetting("earnings.manage_rules", "/settings/incentive-calculator");
  const { data, error } = await (
    await userClient()
  )
    .from("tenant_settings")
    .select("is_incentive_calculator_on")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  // Never the standard value in place of the company's own.
  if (error) throw error;
  const on =
    (data as { is_incentive_calculator_on?: boolean } | null)?.is_incentive_calculator_on ?? true;
  return (
    <div className="app-stack">
      <PageHeader
        title={t("incentiveCalculator.settings.title")}
        breadcrumbs={[t("settings.nav.group")]}
      />
      <Card subtitle={me.isOwner ? undefined : t("incentiveCalculator.settings.ownerOnly")}>
        <CalculatorSwitch initial={on} disabled={!me.isOwner} save={saveCalculatorSwitch} />
        <p>
          <Link href="/earnings/calculator">{t("incentiveCalculator.openCalculator")}</Link>
        </p>
      </Card>
    </div>
  );
}
