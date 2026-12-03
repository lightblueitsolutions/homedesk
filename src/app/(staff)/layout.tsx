import type { ReactNode } from "react";
import { AppShell } from "@/core/shell/AppShell";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { NotificationBell } from "@/modules/messaging/components/NotificationBell";
import { AnnouncementBanner } from "@/modules/announcements/components/AnnouncementBanner";
import { DEFAULT_TIME_ZONE } from "@/core/dates";
import { customerLabelVars, sampleCustomerLabel } from "@/modules/customers/lib/label";
import { companyPlan } from "@/core/auth/company-plan";
import { CompanyStatusBanner } from "@/core/shell/CompanyStatusBanner";
import { loadRailCounts } from "@/core/shell/rail-counts";

export const dynamic = "force-dynamic";

export default async function StaffLayout({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  // The menu uses the company's own customer word ("Patients" for a clinic).
  const supabase = await userClient();
  const { data } = await supabase
    .from("tenant_settings")
    .select("customer_label_singular, customer_label_plural, time_zone")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  // The person's own left menu colour (light or dark), read as themselves.
  const { data: profile } = await supabase
    .from("staff_profiles")
    .select("rail_tone")
    .eq("id", me.staffId)
    .maybeSingle();
  // The company's plan: modules that are off leave the menu; a read-only company sees a banner.
  const plan = await companyPlan();
  const railCounts = await loadRailCounts(supabase, me.staffId);
  const { data: landing } = await supabase.rpc("my_landing_path");
  const railTone =
    (profile as { rail_tone?: string } | null)?.rail_tone === "light" ? "light" : "dark";
  const label = data
    ? { singular: data.customer_label_singular, plural: data.customer_label_plural }
    : sampleCustomerLabel;
  return (
    <AppShell
      labelVars={customerLabelVars(label)}
      railTone={railTone}
      railCounts={railCounts}
      railUser={{ name: me.fullName, role: me.roleName }}
      homeHref={typeof landing === "string" ? landing : "/"}
      menuAccess={me.isOwner ? "all" : Object.keys(me.permissions)}
      modulesOff={plan?.modulesOff ?? []}
      account={
        <>
          <NotificationBell />
          <UserMenu name={me.fullName} profileHref="/me" signInPath="/sign-in" />
          <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/sign-in" />
        </>
      }
    >
      <CompanyStatusBanner plan={plan} />
      <AnnouncementBanner
        timeZone={data?.time_zone ?? DEFAULT_TIME_ZONE}
        listPath="/announcements"
      />
      {children}
    </AppShell>
  );
}
