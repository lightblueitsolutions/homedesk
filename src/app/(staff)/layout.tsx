import { Suspense, type ReactNode } from "react";
import { ShellLoading } from "@/core/ui/PageLoading";
import { CompanyWordsProvider } from "@/core/i18n/CompanyWordsProvider";
import { AppShell } from "@/core/shell/AppShell";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { NotificationBell } from "@/modules/messaging/components/NotificationBell";
import { AnnouncementBanner } from "@/modules/announcements/components/AnnouncementBanner";
import { DEFAULT_TIME_ZONE } from "@/core/dates";
import { customerLabelVars, sampleCustomerLabel } from "@/modules/customers/lib/label";
import { companyPlan } from "@/core/auth/company-plan";
import { CompanyStatusBanner } from "@/core/shell/CompanyStatusBanner";
import { loadMenuWorkspaces, loadRailCounts } from "@/core/shell/rail-counts";
import { HelpMenu } from "@/core/shell/HelpMenu";
import { getSupportContact } from "@/core/regional/server";

async function StaffFrame({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  // The menu uses the company's own customer word (for example "Members" or "Clients").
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
  const [railCounts, workspaces, support] = await Promise.all([
    loadRailCounts(supabase, me.staffId),
    // The workspaces as rows under Workspace home, for people who may open it.
    can(me, "jobs.view_queue") ? loadMenuWorkspaces(supabase, me.branchIds) : Promise.resolve([]),
    // The help menu's support contact (standard 2.3).
    getSupportContact(me.tenantId),
  ]);
  const { data: landing } = await supabase.rpc("my_landing_path");
  const railTone =
    (profile as { rail_tone?: string } | null)?.rail_tone === "dark" ? "dark" : "light";
  const label = data
    ? { singular: data.customer_label_singular, plural: data.customer_label_plural }
    : sampleCustomerLabel;
  return (
    <CompanyWordsProvider words={me.words}>
      <AppShell
        labelVars={customerLabelVars(label)}
        railTone={railTone}
        railCounts={railCounts}
        workspaces={workspaces}
        railUser={{ name: me.fullName, role: me.roleName }}
        homeHref={typeof landing === "string" ? landing : "/"}
        menuAccess={me.isOwner ? "all" : Object.keys(me.permissions)}
        modulesOff={plan?.modulesOff ?? []}
        account={
          <>
            <NotificationBell />
            <HelpMenu
              contact={support}
              settingsHref={me.isOwner ? "/settings/company" : undefined}
            />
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
    </CompanyWordsProvider>
  );
}

/**
 * The frame reads who is signed in, so it waits inside Suspense: the loading screen shows at once
 * and the real frame replaces it (slow-clicks audit, December 2026).
 */
export default function StaffLayout({ children }: { children: ReactNode }) {
  return (
    <Suspense fallback={<ShellLoading />}>
      <StaffFrame>{children}</StaffFrame>
    </Suspense>
  );
}
