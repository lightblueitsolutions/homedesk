import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { UnlinkedNotice } from "@/modules/leads/components/UnlinkedNotice";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { ItemCallScreen } from "@/modules/leads/components/FollowUpScreen";
import { isUuid } from "@/modules/leads/model";
import { leadsViewer, loadFollowUpItem } from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { itemCall } from "../../leads/actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("leads.followUps.callTitle")} · ${t("shell.product.name")}`,
};

/** A follow-up call (win-back, call-backs) with the lead outcomes. */
export default async function FollowUpItemPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ unlinked?: string; job?: string }>;
}) {
  const me = await requireStaff();
  const { id } = await params;
  const { unlinked, job } = await searchParams;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [item, viewer] = await Promise.all([loadFollowUpItem(db, id), leadsViewer(db, me)]);
  if (!item) notFound();
  return (
    <>
      <UnlinkedNotice reason={unlinked} jobId={job} />
      <ItemCallScreen
        item={item}
        timeZone={viewer.timeZone}
        countryCode={viewer.countryCode}
        save={itemCall}
      />
    </>
  );
}
