import { Suspense, type ReactNode } from "react";
import { ShellLoading } from "@/core/ui/PageLoading";
import { CompanyWordsProvider } from "@/core/i18n/CompanyWordsProvider";
import { ReportTags } from "@/core/monitoring/ReportTags";
import { tagServerReports } from "@/core/monitoring/tag-server";
import { AppShell } from "@/core/shell/AppShell";
import { displayMark, screenDisplay } from "@/core/display/mark";
import { PhoneMaskProvider } from "@/core/phone/PhoneMaskProvider";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { NotificationBell } from "@/modules/messaging/components/NotificationBell";
import { AnnouncementBanner } from "@/modules/announcements/components/AnnouncementBanner";
import { customerLabelVars, sampleCustomerLabel } from "@/modules/customers/lib/label";
import { companyPlan } from "@/core/auth/company-plan";
import { CompanyStatusBanner } from "@/core/shell/CompanyStatusBanner";
import { loadMenuWorkspaces, loadRailCounts } from "@/core/shell/rail-counts";
import { HelpMenu } from "@/core/shell/HelpMenu";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { logoSrc } from "@/modules/access/logos/model";
import { getRegionalSettings, getSupportContact } from "@/core/regional/server";
import { loadTopQuickButtons } from "@/modules/jobs/server/data";
import { TopQuickEntry } from "@/modules/jobs/components/TopQuickEntry";
import { createQuickEntry } from "./jobs/actions";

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
  const [
    settings,
    profile,
    plan,
    railCounts,
    workspaces,
    support,
    landing,
    quickButtons,
    regional,
  ] = await Promise.all([
    // The menu uses the company's own customer word (for example "Members" or "Clients").
    supabase
      .from("tenant_settings")
      .select(
        "customer_label_singular, customer_label_plural, phone_country_code, clock_show_date, mask_phones, logo_path",
      )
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
    mayQuickEntry ? loadTopQuickButtons(supabase, me.branchIds) : Promise.resolve([]),
    // Shares its one read with the support contact above.
    getRegionalSettings(me.tenantId),
  ]);
  const data = settings.data;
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
            railUser={{ name: me.fullName, role: me.roleName }}
            homeHref={typeof landing.data === "string" ? landing.data : "/"}
            menuAccess={me.isOwner ? "all" : Object.keys(me.permissions)}
            modulesOff={plan?.modulesOff ?? []}
            quickEntry={
              quickButtons.length ? (
                <TopQuickEntry
                  buttons={quickButtons}
                  countryCode={
                    (data as { phone_country_code?: string } | null)?.phone_country_code ?? "+91"
                  }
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
                  // Standard 6.1 §2.3: the company logo beside the person's name.
                  companyLogo={logoSrc((data?.logo_path as string | null | undefined) ?? null)}
                  signInPath="/sign-in"
                />
                <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/sign-in" />
              </>
            }
          >
            <CompanyStatusBanner plan={plan} />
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
