import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { BranchFormats } from "@/core/regional/BranchFormats";
import { isUuid } from "@/modules/jobs/model";
import { loadTrip } from "@/modules/jobs/server/data";
import { TripScreen } from "@/modules/jobs/components/TripScreen";
import { loadMoneySettings } from "@/modules/money/server/data";
import "@/modules/money/components/money.css";

export const metadata: Metadata = {
  title: `${t("jobs.trip.title")} · ${t("shell.product.name")}`,
};

/** One trip (DL-5911). The database shows it to whoever may see one of its orders. */
export default async function TripPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [trip, money] = await Promise.all([loadTrip(db, id), loadMoneySettings(db, me.tenantId)]);
  if (!trip) notFound();
  return (
    <BranchFormats tenantId={me.tenantId} branchId={trip.branch_id}>
      <TripScreen trip={trip} currency={money.currency} />
    </BranchFormats>
  );
}
