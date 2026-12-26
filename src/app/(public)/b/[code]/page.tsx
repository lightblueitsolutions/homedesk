import type { Metadata } from "next";
import { headers } from "next/headers";
import { t } from "@/core/i18n";
import { visitorIp } from "@/core/auth/request";
import { BookingPage } from "@/modules/booking/components/BookingPage";
import { loadBookingPage } from "@/modules/booking/server/public";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { linkFormats } from "@/core/regional/server";

export const metadata: Metadata = {
  title: `${t("booking.public.tabTitle")} · ${t("shell.product.name")}`,
};

/**
 * A branch's public "request a job" page (Phase 3 section 9.1). No staff sign-in: the link code,
 * then a one-time code by SMS. Shows only the branch's trade name, phone and workspaces until the
 * customer proves their mobile number.
 */
export default async function BookingLinkPage({ params }: { params: Promise<{ code: string }> }) {
  const { code } = await params;
  const page = await loadBookingPage(code, visitorIp(await headers()));
  const { state, ...view } = page;
  // Asked only for a page that opens, so a wrong, closed or blocked code learns nothing.
  const settings = state === "open" ? (await linkFormats("booking", code)).settings : null;
  return (
    <RegionalProvider settings={settings}>
      <BookingPage code={code} state={state} view={view} timeZone={view.time_zone ?? "UTC"} />
    </RegionalProvider>
  );
}
