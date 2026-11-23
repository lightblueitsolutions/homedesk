import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { FollowUpScreen } from "@/modules/leads/components/FollowUpScreen";
import { leadsViewer, loadFollowUps } from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { refreshFollowUps } from "../leads/actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("leads.followUps.title")} · ${t("shell.product.name")}`,
};

/** The Follow-up list (Phase 2 section 4.1): RC, BM, OW and lead owners. */
export default async function FollowUpsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const viewer = await leadsViewer(db, me);
  if (!viewer.works && !viewer.manages && !viewer.desk) redirect("/");
  const list = await loadFollowUps(db, false);
  return (
    <FollowUpScreen
      initial={list}
      timeZone={viewer.timeZone}
      countryCode={viewer.countryCode}
      refresh={refreshFollowUps}
    />
  );
}
