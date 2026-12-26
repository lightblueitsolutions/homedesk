import type { Metadata } from "next";
import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";

import { userClient } from "@/core/auth/supabase";
import { loadBookingSettings } from "@/modules/booking/server/data";
import { BookingSettings } from "@/modules/booking/components/BookingSettings";
import { isSmsConfigured } from "@/modules/sms/server/gateway";
import { SmsNotSetUpNotice } from "@/modules/sms/ui/SmsNotSetUpNotice";

export const metadata: Metadata = {
  title: `${t("booking.settings.title")} · ${t("shell.product.name")}`,
};

/**
 * Booking link and Appointments (Phase 3 section 9). Everyone with "Manage settings" sees it; the
 * Owner changes the company switches, and branch links and slots are changed per branch.
 */
export default async function BookingLinkSettingsPage() {
  const me = await requireScreen("booking_rules", "/settings/booking-link");
  const data = await loadBookingSettings(await userClient());
  return (
    <div className="app-stack">
      <PageHeader title={t("booking.settings.title")} breadcrumbs={[t("settings.nav.group")]} />
      {isSmsConfigured() ? null : <SmsNotSetUpNotice where="booking" />}
      <Card subtitle={t("booking.settings.intro")}>
        {data ? (
          <MayChange ok={maySetting(me, "booking_rules", "manage")} still>
            <BookingSettings initial={data} />
          </MayChange>
        ) : (
          <p>{t("booking.errors.not_allowed")}</p>
        )}
      </Card>
    </div>
  );
}
