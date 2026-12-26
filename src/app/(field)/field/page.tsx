import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { FieldHome } from "@/modules/field/components/FieldHome";
import { loadFieldHome } from "@/modules/field/server/data";

export const metadata: Metadata = {
  title: `${t("field.home.title")} · ${t("shell.product.name")}`,
};

/** Field staff home: current and upcoming jobs, today's completed, cash in hand. */
export default async function FieldHomePage() {
  await requireStaff();
  const db = await userClient();
  const data = await loadFieldHome(db);
  if (!data) return <p className="app-empty">{t("field.errors.failed")}</p>;
  return <FieldHome data={data} />;
}
