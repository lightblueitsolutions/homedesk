import type { Metadata } from "next";
import { headers } from "next/headers";
import { t } from "@/core/i18n";
import { visitorIp } from "@/core/auth/request";
import { CapturePage } from "@/modules/locate/components/CapturePage";
import { loadLocatePage } from "@/modules/locate/server/public";

export const metadata: Metadata = {
  title: `${t("locate.page.tabTitle")} · ${t("shell.product.name")}`,
};

/** The customer's location page for one link (DL-1201). No sign-in. */
export default async function LocatePage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  const data = await loadLocatePage(code, visitorIp(await headers()));
  return <CapturePage code={code} state={data.state} branch={data.branch} />;
}
