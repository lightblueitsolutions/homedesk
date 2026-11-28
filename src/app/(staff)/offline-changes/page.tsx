import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { ConflictList, type ConflictRow } from "@/modules/offline/components/ConflictList";
import { reviewOfflineConflict } from "../settings/offline-mode/actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("offline.conflicts.title")} · ${t("shell.product.name")}`,
};

/**
 * The offline conflict log (Phase 3 section 15): changes a later change replaced, and offline
 * payments the money rules refused. Desk staff of the branch read it; the Owner and the branch
 * manager mark rows reviewed (the database decides both).
 */
export default async function OfflineChangesPage({
  searchParams,
}: {
  searchParams: Promise<{ reviewed?: string }>;
}) {
  const me = await requireStaff("jobs.view_queue");
  const { reviewed } = await searchParams;
  const showReviewed = reviewed === "1";
  const db = await userClient();
  const [{ data }, { data: settings }] = await Promise.all([
    db.rpc("offline_conflict_list", { p_show_reviewed: showReviewed }),
    db
      .from("tenant_settings")
      .select("time_zone, currency_code")
      .eq("tenant_id", me.tenantId)
      .maybeSingle(),
  ]);
  return (
    <div className="app-stack">
      <PageHeader title={t("offline.conflicts.title")} />
      <ConflictList
        rows={(data as ConflictRow[] | null) ?? []}
        showReviewed={showReviewed}
        timeZone={(settings as { time_zone?: string } | null)?.time_zone ?? "Asia/Kolkata"}
        currency={(settings as { currency_code?: string } | null)?.currency_code ?? ""}
        review={reviewOfflineConflict}
      />
    </div>
  );
}
