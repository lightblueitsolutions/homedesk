import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { UnlinkedNotice } from "@/modules/leads/components/UnlinkedNotice";
import { leadsViewer } from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { isUuid } from "@/modules/recurring/model";
import { finishItem, openMessage, recordCall } from "@/modules/recurring/server/actions";
import { loadCall } from "@/modules/recurring/server/data";
import { CallScreen } from "@/modules/recurring/ui/CallScreen";

export const metadata: Metadata = {
  title: `${t("recurring.call.title")} · ${t("shell.product.name")}`,
};

/** One call or task about a recurring order, for whoever works the follow-up list. */
export default async function RecurringCallPage({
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
  const [call, viewer] = await Promise.all([loadCall(db, id), leadsViewer(db, me)]);
  if (!call) notFound();
  return (
    <>
      <UnlinkedNotice reason={unlinked} jobId={job} />
      <CallScreen
        call={call}
        countryCode={viewer.countryCode}
        timeZone={viewer.timeZone}
        canMakeOrder={call.can_make_order && can(me, "jobs.create_first_entry")}
        save={recordCall}
        finish={finishItem}
        openMessage={openMessage}
      />
    </>
  );
}
