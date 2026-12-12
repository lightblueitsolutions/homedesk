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
import { getRegionalSettings, getSupportContact } from "@/core/regional/server";
import { activeBranch } from "@/core/branch/active";
import { setActiveBranch } from "@/core/branch/actions";
import { BranchPicker } from "@/core/branch/BranchPicker";

async function StaffFrame({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  // Everything the frame needs, read in one round (slow-clicks audit step 4, DL-2837). Each read
  // is made as the signed-in person, so row rules still decide what comes back; none depends on
  // another, so they run side by side instead of one after another.
  const supabase = await userClient();
  // The branch picked in the top bar (standard 6.1 section 9.2); null is "All".
  const picked = await activeBranch(me.branchIds);
  const [settings, profile, plan, railCounts, workspaces, support, landing, regional, branchList] =
    await Promise.all([
      // The menu uses the company's own customer word (for example "Members" or "Clients").
      supabase
        .from("tenant_settings")
        .select("customer_label_singular, customer_label_plural, time_zone, clock_show_date")
        .eq("tenant_id", me.tenantId)
        .maybeSingle(),
      // The person's own left menu colour (light or dark), read as themselves.
      supabase.from("staff_profiles").select("rail_tone").eq("id", me.staffId).maybeSingle(),
      // The company's plan: modules that are off leave the menu; a read-only company sees a banner.
      companyPlan(),
      loadRailCounts(supabase, me.staffId),
      // The workspaces as rows under Workspace home, for people who may open it.
      can(me, "jobs.view_queue") ? loadMenuWorkspaces(supabase, me.branchIds) : Promise.resolve([]),
      // The help menu's support contact (standard 2.3).
      getSupportContact(me.tenantId),
      supabase.rpc("my_landing_path"),
      // The clock's time zone and formats: the picked branch's, else the company's (standard 9.4;
      // the browser's zone is never used). Shared with every screen in the same request that asks for them.
      getRegionalSettings(me.tenantId, picked),
      // The top-bar branch picker, for people who work in two or more branches (section 9.2).
      me.branchIds.length > 1
        ? supabase
            .from("branches")
            .select("id, name")
            .eq("is_active", true)
            .in("id", me.branchIds)
            .order("name")
        : Promise.resolve({ data: [] as { id: string; name: string }[] }),
    ]);
  const data = settings.data;
  const railTone =
    (profile.data as { rail_tone?: string } | null)?.rail_tone === "dark" ? "dark" : "light";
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
        clock={
          regional
            ? {
                timeZone: regional.timeZone,
                timeFormat: regional.timeFormat,
                dateFormat: regional.dateFormat,
                showDate: (data as { clock_show_date?: boolean } | null)?.clock_show_date === true,
              }
            : undefined
        }
        branchPicker={
          <BranchPicker
            key={picked ?? "all"}
            branches={(branchList.data ?? []) as { id: string; name: string }[]}
            active={picked}
            save={setActiveBranch}
          />
        }
        railUser={{ name: me.fullName, role: me.roleName }}
        homeHref={typeof landing.data === "string" ? landing.data : "/"}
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
