import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { getAccess } from "@/core/auth/access";
import { companyPlan } from "@/core/auth/company-plan";
import { isEmailConfigured } from "@/core/auth/email";
import { userClient } from "@/core/auth/supabase";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { getRegionalSettings } from "@/core/regional/server";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import type { CompanyDownloads } from "@/modules/export/model";
import { ExportScreen } from "@/modules/export/ui/ExportScreen";

export const metadata: Metadata = {
  title: `${t("companyExport.title")} · ${t("shell.product.name")}`,
};

/** The full company download (docs/reports.md section 6, DL-6400). Only a Super Admin. */
export default async function ExportPage() {
  const access = await getAccess();
  if (!access) redirect("/sign-in");
  if (access.kind !== "staff") redirect("/platform");
  if (!access.isOwner) redirect("/");
  const [plan, downloads, regional] = await Promise.all([
    companyPlan(),
    userClient().then((db) => db.rpc("company_downloads")),
    getRegionalSettings(access.tenantId),
  ]);
  return (
    <AuthFrame
      title={t("companyExport.title")}
      subtitle={access.company}
      eyebrow={t("companyExport.eyebrow")}
    >
      <RegionalProvider settings={regional}>
        <ExportScreen
          removal={plan?.status === "scheduled_for_removal"}
          emailReady={isEmailConfigured()}
          first={
            (downloads.data as CompanyDownloads | null) ?? {
              has_email: false,
              has_password: true,
              downloads: [],
            }
          }
        />
      </RegionalProvider>
    </AuthFrame>
  );
}
