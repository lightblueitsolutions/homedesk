import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { getAccess } from "@/core/auth/access";
import { companyPlan } from "@/core/auth/company-plan";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { ExportScreen } from "@/modules/export/ui/ExportScreen";

export const metadata: Metadata = {
  title: `${t("companyExport.title")} · ${t("shell.product.name")}`,
};

/** The Owner's full download (review S2-4, DL-1529). Only the Owner. */
export default async function ExportPage() {
  const access = await getAccess();
  if (!access) redirect("/sign-in");
  if (access.kind !== "staff") redirect("/platform");
  if (!access.isOwner) redirect("/");
  const plan = await companyPlan();
  return (
    <AuthFrame
      eyebrow={t("companyExport.eyebrow")}
      title={t("companyExport.title")}
      subtitle={access.company}
    >
      <ExportScreen removal={plan?.status === "scheduled_for_removal"} />
    </AuthFrame>
  );
}
