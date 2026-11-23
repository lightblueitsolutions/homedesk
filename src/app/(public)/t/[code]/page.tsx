import type { Metadata } from "next";
import { headers } from "next/headers";
import { t } from "@/core/i18n";
import { visitorIp } from "@/core/auth/request";
import { TrackingView } from "@/modules/field/components/TrackingView";
import { loadTracking } from "@/modules/field/server/tracking";

export const metadata: Metadata = {
  title: `${t("field.tracking.title")} · ${t("shell.product.name")}`,
};

/** The customer's tracking page for one order (Phase 1 section 8.3). */
export default async function TrackingPage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  const data = await loadTracking(code, visitorIp(await headers()), true);
  return <TrackingView code={code} initial={data} />;
}
