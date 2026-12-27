import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { markSetupStep } from "@/modules/setup/server/actions";
import { loadSetup, loadSetupFacts, loadSetupShown } from "@/modules/setup/server/data";
import { SetupWizard } from "@/modules/setup/ui/SetupWizard";

export const metadata: Metadata = {
  title: `${t("setup.title")} · ${t("shell.product.name")}`,
};

/**
 * The Owner's setup wizard (Phase 4 section 5). Only the Owner, until it is finished and while the
 * company profile shows it again (DL-5867).
 */
export default async function SetupPage() {
  const me = await requireStaff();
  if (!me.isOwner) redirect("/");
  const db = await userClient();
  const [state, facts, shown] = await Promise.all([
    loadSetup(db, me.tenantId),
    loadSetupFacts(db, me.tenantId),
    loadSetupShown(db, me.tenantId),
  ]);
  if (state.finished && !shown) redirect("/settings");
  return (
    <div className="app-stack">
      <PageHeader title={t("setup.title")} />
      <p className="app-muted">{t("setup.intro")}</p>
      <SetupWizard state={state} facts={facts} mark={markSetupStep} />
    </div>
  );
}
