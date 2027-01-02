import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { loadDispatchOptions } from "@/modules/field/server/data";
import { loadBatches } from "@/modules/field-extras/server/data";
import { BatchesScreen, type BatchWithOptions } from "@/modules/field-extras/ui/BatchesScreen";
import { pageBranch } from "@/core/branch/active";

export const metadata: Metadata = {
  title: `${t("fieldExtras.batches.title")} · ${t("shell.product.name")}`,
};

/** So many batches stand on the page; the rest follow when these are sent out. */
const SHOWN = 20;

/** Route batches (Phase 3 section 12): the branch's Ready jobs grouped for one driver. */
export default async function BatchesPage({
  searchParams,
}: {
  searchParams: Promise<{ branch?: string }>;
}) {
  const me = await requireStaff("jobs.dispatch");
  // The page's own ?branch=, else the branch picked in the top bar (standard 6.1 section 9.2).
  const branch = await pageBranch((await searchParams).branch, me.branchIds);
  const db = await userClient();
  const { data } = await db
    .from("branches")
    .select("id, name")
    .eq("is_active", true)
    .order("name")
    .limit(100);
  const branches = ((data ?? []) as Array<{ id: string; name: string }>).filter(
    (b) => me.isOwner || me.jobBranchIds.includes(b.id),
  );
  if (!branches.length) return <p className="app-empty">{t("fieldExtras.batches.none")}</p>;
  const chosen = branches.find((b) => isUuid(branch) && b.id === branch) ?? branches[0]!;
  const batches = (await loadBatches(db, chosen.id)) ?? [];
  // The dispatch choices of each batch come from its first job (people, transport, vehicles).
  const entries: BatchWithOptions[] = await Promise.all(
    batches.slice(0, SHOWN).map(async (batch) => ({
      batch,
      options: await loadDispatchOptions(db, batch.jobs[0]!.id),
    })),
  );
  return (
    <BatchesScreen
      branches={branches}
      branchId={chosen.id}
      entries={entries}
      more={Math.max(0, batches.length - SHOWN)}
    />
  );
}
