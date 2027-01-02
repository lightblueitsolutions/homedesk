import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { moduleOn } from "@/core/auth/company-plan";
import { userClient } from "@/core/auth/supabase";
import { FieldHome } from "@/modules/field/components/FieldHome";
import { loadFieldHome } from "@/modules/field/server/data";

export const metadata: Metadata = {
  title: `${t("field.home.title")} · ${t("shell.product.name")}`,
};

/** Field staff home: current and upcoming jobs, today's completed, cash in hand. */
export default async function FieldHomePage() {
  const me = await requireStaff();
  const db = await userClient();
  const [data, scorecard] = await Promise.all([loadFieldHome(db), moduleOn("insights")]);
  if (!data) return <p className="app-empty">{t("field.errors.failed")}</p>;
  return <FieldHome data={data} scorecard={scorecard} earnings={can(me, "earnings.view_own")} />;
}
