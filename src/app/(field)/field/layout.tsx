import { Suspense, type ReactNode } from "react";
import { ShellLoading } from "@/core/ui/PageLoading";
import { CompanyWordsProvider } from "@/core/i18n/CompanyWordsProvider";
import { ReportTags } from "@/core/monitoring/ReportTags";
import { tagServerReports } from "@/core/monitoring/tag-server";
import { FieldShell } from "@/core/shell/FieldShell";
import { requireStaff } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { AnnouncementBanner } from "@/modules/announcements/components/AnnouncementBanner";
import { DEFAULT_TIME_ZONE } from "@/core/dates";
import { userClient } from "@/core/auth/supabase";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { OfflineBar } from "@/modules/offline/components/OfflineBar";
import { DriverAppBanner } from "@/modules/driver-app/components/DriverAppBanner";
import "@/modules/driver-app/components/driver-app.css";
import { abandonJobFile, prepareJobFile } from "@/app/(staff)/jobs/actions";
import { HelpMenu } from "@/core/shell/HelpMenu";
import { getSupportContact } from "@/core/regional/server";

async function FieldFrame({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  await tagServerReports({ tenantId: me.tenantId, role: me.isOwner ? "owner" : me.roleName });
  const db = await userClient();
  const [{ data }, { data: landing }, support] = await Promise.all([
    db.from("tenant_settings").select("time_zone").eq("tenant_id", me.tenantId).maybeSingle(),
    db.rpc("my_landing_path"),
    getSupportContact(me.tenantId),
  ]);
  return (
    <CompanyWordsProvider words={me.words}>
      <ReportTags tenantId={me.tenantId} role={me.isOwner ? "owner" : me.roleName} />
      <FieldShell
        homeHref={typeof landing === "string" ? landing : "/field"}
        account={
          <>
            <HelpMenu contact={support} />
            <UserMenu name={me.fullName} profileHref="/me" signInPath="/sign-in" />
            <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/sign-in" />
          </>
        }
      >
        {/* Offline mode (Phase 3 section 15): the bar, the saved jobs and sending what waits. */}
        <OfflineBar photos={{ prepare: prepareJobFile, abandon: abandonJobFile }} />
        {/* Android driver app: until location is allowed all the time (DL-4206). */}
        <DriverAppBanner />
        <AnnouncementBanner
          timeZone={data?.time_zone ?? DEFAULT_TIME_ZONE}
          listPath="/field/announcements"
        />
        {children}
      </FieldShell>
    </CompanyWordsProvider>
  );
}

/**
 * The frame reads who is signed in, so it waits inside Suspense: the loading screen shows at once
 * and the real frame replaces it (slow-clicks audit, December 2026).
 */
export default function FieldLayout({ children }: { children: ReactNode }) {
  return (
    <Suspense fallback={<ShellLoading rail={false} />}>
      <FieldFrame>{children}</FieldFrame>
    </Suspense>
  );
}
