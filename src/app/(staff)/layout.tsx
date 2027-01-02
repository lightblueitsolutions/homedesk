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
import { myAnnouncements } from "@/modules/announcements/server/data";
import { customerLabelVars, sampleCustomerLabel } from "@/modules/customers/lib/label";
import { parseCompanyPlan } from "@/core/auth/company-plan";
import { CompanyStatusBanner } from "@/core/shell/CompanyStatusBanner";
import { staffMenu } from "@/core/shell/staff-menu";
import { TwoFactorBanner } from "@/core/shell/TwoFactorBanner";
import { twoFactorWhen } from "@/core/shell/two-factor-when";
import { loadStaffFrame } from "@/core/shell/frame";
import { menuWorkspaces, railCounts } from "@/core/shell/rail-counts";
import { HelpMenu } from "@/core/shell/HelpMenu";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { regionalFrom, supportFrom } from "@/core/regional/server";
import { markSetupStep } from "@/modules/setup/server/actions";
import { loadSetup } from "@/modules/setup/server/data";
import { SetupBarLater } from "@/modules/setup/ui/SetupBarLater";
import { SetupGate } from "@/modules/setup/ui/SetupGate";
import { pickTopQuickButtons } from "@/modules/jobs/top-quick";
import { TopQuickEntryLater } from "@/modules/jobs/components/TopQuickEntryLater";
import { createQuickEntry } from "./jobs/actions";
import { rememberedBranch } from "@/core/branch/active";
import { setActiveBranch } from "@/core/branch/actions";
import { BranchPicker } from "@/core/branch/BranchPicker";
import { pickerBranches } from "@/core/branch/names";

async function StaffFrame({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  await tagServerReports({ tenantId: me.tenantId, role: me.isOwner ? "owner" : me.roleName });
  const supabase = await userClient();
  // The announcements above the page start now, not when the frame is drawn; Home shares the answer.
  myAnnouncements().catch(() => undefined);
  // The location picked in the top bar on this device (standard 6.1 section 9.2); null is "All".
  const remembered = await rememberedBranch(me.branchIds);
  // Everything the frame needs in one trip (DL-5752), read as the signed-in person: the company's
  // words and switches, the person's menu colour, the plan, where they land, the menu's numbers and
  // workspaces, the locations of the picker and the Quick Entry buttons.
  const frame = await loadStaffFrame(supabase, remembered);
  // The company's plan: modules that are off leave the menu; a read-only company sees a banner.
  const plan = parseCompanyPlan(frame?.plan);
  const regional = regionalFrom(frame?.settings, null);
  // Quick Entry buttons (for example "Emergency Visit") sit in the top bar of every page for people
  // who may make first entries, in the branches each button is switched on for (DL-5100). The
  // database checks the same again when a button is used (create_quick_entry).
  const quickButtons =
    frame && can(me, "jobs.create_first_entry")
      ? pickTopQuickButtons({
          myBranchIds: me.jobBranchIds,
          buttons: frame.buttons,
          buttonBranches: frame.button_branches,
          branchWorkspaces: frame.branch_workspaces,
          branches: frame.branches,
          workspaces: frame.workspaces,
        })
      : [];
  // Read only while the company is being set up, or while its Owner shows the steps again (DL-5867).
  const landing = frame?.landing ?? "/";
  const setup =
    landing === "/setup" || (me.isOwner && frame?.settings?.is_setup_shown === true)
      ? await loadSetup(supabase, me.tenantId)
      : null;
  // People in two or more locations get the picker.
  const branches = pickerBranches(frame?.branches, me.branchIds);
  // A location closed since it was picked is no longer in the list, and counts as "All".
  const picked = branches.some((b) => b.id === remembered) ? remembered : null;
  const data = frame?.settings as {
    customer_label_singular: string;
    customer_label_plural: string;
    phone_country_code?: string;
  } | null;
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
            menu={staffMenu({
              access: menuAccessOf(me.isOwner, me.permissions),
              modulesOff: plan?.modulesOff,
              labelVars: customerLabelVars(label),
            })}
            railTone={frame?.rail_tone === "dark" ? "dark" : "light"}
            railCounts={railCounts(frame)}
            // The workspaces as rows under Workspace home, for people who may open it.
            workspaces={can(me, "jobs.view_queue") ? menuWorkspaces(frame, me.jobBranchIds) : []}
            clockShowDate={display.showDate}
            // The clock follows the picked location's own time zone and formats (standard 9.4).
            clockSettings={picked ? regionalFrom(frame?.settings, frame?.branch_formats) : null}
            branchPicker={
              branches.length > 1 ? (
                <BranchPicker branches={branches} active={picked} save={setActiveBranch} />
              ) : undefined
            }
            railUser={{ name: me.fullName, role: me.roleName }}
            homeHref={landing}
            quickEntry={
              quickButtons.length ? (
                <TopQuickEntryLater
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
                  contact={supportFrom(frame?.settings)}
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
            <SetupGate open={landing === "/setup"} />
            {setup ? <SetupBarLater state={setup} mark={markSetupStep} /> : null}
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
