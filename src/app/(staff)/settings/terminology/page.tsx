import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { userClient } from "@/core/auth/supabase";
import { requireSetting } from "@/modules/settings/server/frame";
import { TerminologyScreen } from "@/modules/settings/components/TerminologyScreen";
import { saveTerminology } from "@/modules/settings/server/terminology";
import { TERM_KEYS, type TermWords } from "@/modules/settings/terminology";

export const metadata: Metadata = {
  title: `${t("settings.screens6.names.settings-terminology")} · ${t("shell.product.name")}`,
};

/** Terminology (standard 6.1 §8.7): everyone who may open company settings sees it; the Super Admin changes it. */
export default async function TerminologyPage({
  searchParams,
}: {
  searchParams: Promise<{ saved?: string }>;
}) {
  const { saved } = await searchParams;
  const me = await requireSetting("access.manage_settings", "/settings/terminology");
  const db = await userClient();
  const { data } = await db
    .from("tenant_settings")
    .select(TERM_KEYS.join(", "))
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  if (!data) notFound();
  const row = data as unknown as Record<string, unknown>;
  const initial = Object.fromEntries(
    TERM_KEYS.map((k) => [k, typeof row[k] === "string" ? (row[k] as string) : ""]),
  ) as unknown as TermWords;
  return (
    <TerminologyScreen
      initial={initial}
      canEdit={me.isOwner}
      save={saveTerminology}
      justSaved={saved === "1"}
    />
  );
}
