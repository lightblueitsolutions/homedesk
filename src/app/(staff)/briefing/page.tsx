import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { BriefingScreen } from "@/modules/briefing/components/BriefingScreen";
import { dayFromQuery } from "@/modules/briefing/model";
import { loadBriefing } from "@/modules/briefing/server/data";

export const metadata: Metadata = {
  title: `${t("briefing.title")} · ${t("shell.product.name")}`,
};

/** The morning briefing of a day: ?day=YYYY-MM-DD, today's without it. The database decides. */
export default async function BriefingPage({
  searchParams,
}: {
  searchParams: Promise<{ day?: string | string[] }>;
}) {
  const me = await requireStaff();
  const day = dayFromQuery((await searchParams).day);
  const [briefing, formats] = await Promise.all([
    loadBriefing(await userClient(), day),
    getFormats(me.tenantId),
  ]);
  if (!briefing) return <p className="app-empty">{t("briefing.none")}</p>;
  return <BriefingScreen briefing={briefing} formats={formats} />;
}
