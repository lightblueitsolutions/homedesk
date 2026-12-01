import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadAppointmentPlaces } from "@/modules/booking/server/data";
import { AppointmentsCalendar } from "@/modules/booking/components/AppointmentsCalendar";
import { loadMoneySettings } from "@/modules/money/server/data";
import { todayIn } from "@/modules/booking/model";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("booking.calendar.title")} · ${t("shell.product.name")}`,
};

/** The Appointments calendar: booked slots per branch and workspace (Phase 3 section 9.2). */
export default async function AppointmentsPage() {
  const me = await requireStaff("jobs.view_queue");
  const db = await userClient();
  const [places, settings] = await Promise.all([
    loadAppointmentPlaces(db),
    loadMoneySettings(db, me.tenantId),
  ]);
  return (
    <div className="app-stack">
      <PageHeader title={t("booking.calendar.title")} />
      <Card subtitle={t("booking.calendar.intro")}>
        <AppointmentsCalendar
          places={places}
          today={todayIn(settings.timeZone)}
          timeZone={settings.timeZone}
        />
      </Card>
    </div>
  );
}
