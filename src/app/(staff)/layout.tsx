import { Suspense, type ReactNode } from "react";
import { ShellLoading } from "@/core/ui/PageLoading";
import { CompanyWordsProvider } from "@/core/i18n/CompanyWordsProvider";
import { ReportTags } from "@/core/monitoring/ReportTags";
import { tagServerReports } from "@/core/monitoring/tag-server";
import { AppShell } from "@/core/shell/AppShell";
import { displayMark, screenDisplay } from "@/core/display/mark";
import { PhoneMaskProvider } from "@/core/phone/PhoneMaskProvider";
import { can, requireStaff } from "@/core/auth/access";
import { menuAccessOf } from "@/core/nav/visible";
import { userClient } from "@/core/auth/supabase";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { NotificationBell } from "@/modules/messaging/components/NotificationBell";
import { AnnouncementBanner } from "@/modules/announcements/components/AnnouncementBanner";
import { customerLabelVars, sampleCustomerLabel } from "@/modules/customers/lib/label";
import { companyPlan } from "@/core/auth/company-plan";
import { CompanyStatusBanner } from "@/core/shell/CompanyStatusBanner";
import { TwoFactorBanner } from "@/core/shell/TwoFactorBanner";
import { twoFactorWhen } from "@/core/shell/two-factor-when";
import { loadMenuNumbers } from "@/core/shell/rail-counts";
import { HelpMenu } from "@/core/shell/HelpMenu";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { getCompanyLook, getRegionalSettings, getSupportContact } from "@/core/regional/server";
import { markSetupStep } from "@/modules/setup/server/actions";
import { loadSetup } from "@/modules/setup/server/data";
import { SetupBar } from "@/modules/setup/ui/SetupBar";
import { SetupGate } from "@/modules/setup/ui/SetupGate";
import { loadTopQuickButtons } from "@/modules/jobs/server/data";
import { TopQuickEntry } from "@/modules/jobs/components/TopQuickEntry";
import { createQuickEntry } from "./jobs/actions";
import { rememberedBranch } from "@/core/branch/active";
import { setActiveBranch } from "@/core/branch/actions";
import { BranchPicker } from "@/core/branch/BranchPicker";
import { pickerBranches } from "@/core/branch/names";

async function StaffFrame({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  await tagServerReports({ tenantId: me.tenantId, role: me.isOwner ? "owner" : me.roleName });
  // Everything the frame needs, read in one round (slow-clicks audit step 4, DL-2837). Each read
  // is made as the signed-in person, so row rules still decide what comes back; none depends on
  // another, so they run side by side instead of one after another.
  const supabase = await userClient();
  // Quick Entry buttons (for example "Emergency Visit") sit in the top bar of every page for people
  // who may make first entries, in the branches each button is switched on for (DL-5100). The
  // database checks the same again when a button is used (create_quick_entry).
  const mayQuickEntry = can(me, "jobs.create_first_entry");
  // The location picked in the top bar on this device (standard 6.1 section 9.2); null is "All".
  const remembered = await rememberedBranch(me.branchIds);
  // People in two or more locations get the picker. The names come with the person's own row, so
  // the frame makes no extra trip (DL-3461); row rules still decide which locations come back.
  const mayPick = me.branchIds.length > 1;
  const [
    data,
    profile,
    plan,
    { railCounts, workspaces },
    support,
    landing,
    quickButtons,
    regional,
    pickedRegional,
  ] = await Promise.all([
    // The menu uses the company's own customer word (for example "Members" or "Clients").
    getCompanyLook(me.tenantId),
    // The person's own left menu colour (light or dark), read as themselves.
    supabase
      .from("staff_profiles")
      .select(
        mayPick
          ? "rail_tone, tenants!staff_profiles_tenant_id_fkey(branches!branches_tenant_id_fkey(id, name, short_name, is_active))"
          : "rail_tone",
      )
      .eq("id", me.staffId)
      .maybeSingle(),
    // The company's plan: modules that are off leave the menu; a read-only company sees a banner.
    companyPlan(),
    // The menu's small numbers, and the workspaces as rows under Workspace home for people who may
    // open it.
    loadMenuNumbers(supabase, me.staffId, can(me, "jobs.view_queue") ? me.jobBranchIds : null),
    // The help menu's support contact (standard 2.3).
    getSupportContact(me.tenantId),
    supabase.rpc("my_landing_path"),
    mayQuickEntry ? loadTopQuickButtons(supabase, me.jobBranchIds) : Promise.resolve([]),
    // Shares its one read with the company's words and the support contact above.
    getRegionalSettings(me.tenantId),
    // The clock follows the picked location's own time zone and formats (standard 9.4).
    remembered ? getRegionalSettings(me.tenantId, remembered) : Promise.resolve(null),
  ]);
  // Read only while the company is being set up, or while its Owner shows the steps again (DL-5867).
  const setup =
    landing.data === "/setup" || (me.isOwner && data?.is_setup_shown === true)
      ? await loadSetup(supabase, me.tenantId)
      : null;
  const branches = pickerBranches(profile.data, me.branchIds);
  // A location closed since it was picked is no longer in the list, and counts as "All".
  const picked = branches.some((b) => b.id === remembered) ? remembered : null;
  const railTone =
    (profile.data as { rail_tone?: string } | null)?.rail_tone === "dark" ? "dark" : "light";
  const label = data
    ? { singular: data.customer_label_singular, plural: data.customer_label_plural }
    : sampleCustomerLabel;
  const display = screenDisplay(data);
  return (
    <CompanyWordsProvider words={me.words} display={displayMark(display)}>
      <ReportTags tenantId={me.tenantId} role={me.isOwner ? "owner" : me.roleName} />
      <RegionalProvider settings={regional}>
        {/* Standard 6.1 section 12.6: the company may hide phone numbers on screen. */}
        <PhoneMaskProvider masked={display.hidePhones}>
          <AppShell
            labelVars={customerLabelVars(label)}
            railTone={railTone}
            railCounts={railCounts}
            workspaces={workspaces}
            clockShowDate={display.showDate}
            clockSettings={picked ? pickedRegional : null}
            branchPicker={
              branches.length > 1 ? (
                <BranchPicker branches={branches} active={picked} save={setActiveBranch} />
              ) : undefined
            }
            railUser={{ name: me.fullName, role: me.roleName }}
            homeHref={typeof landing.data === "string" ? landing.data : "/"}
            menuAccess={menuAccessOf(me.isOwner, me.permissions)}
            modulesOff={plan?.modulesOff ?? []}
            quickEntry={
              quickButtons.length ? (
                <TopQuickEntry
                  buttons={quickButtons}
                  countryCode={data?.phone_country_code ?? "+91"}
                  submit={createQuickEntry}
                />
              ) : undefined
            }
            account={
              <>
                <NotificationBell />
                <HelpMenu
                  contact={support}
                  settingsHref={me.isOwner ? "/settings/company" : undefined}
                />
                <UserMenu
                  name={me.fullName}
                  profileHref="/me"
                  // AI Assistant only when the company and the role allow it (§22.6). my_access
                  // already carries the answer, so the frame makes no extra trip.
                  aiHref={me.aiMenu ? "/me/ai-assistant" : undefined}
                  signInPath="/sign-in"
                />
                <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/sign-in" />
              </>
            }
          >
            {/* Standard 6.1 §2.5: the landing page is the wizard while it is unfinished (DL-3343). */}
            <SetupGate open={landing.data === "/setup"} />
            {setup ? <SetupBar state={setup} mark={markSetupStep} /> : null}
            <CompanyStatusBanner plan={plan} />
            <TwoFactorBanner notice={me.twoFactor} when={await twoFactorWhen(me)} />
            <AnnouncementBanner listPath="/announcements" />
            {children}
          </AppShell>
        </PhoneMaskProvider>
      </RegionalProvider>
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
