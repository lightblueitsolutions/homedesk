import type { ReactNode } from "react";
import { FieldShell } from "@/core/shell/FieldShell";
import { requireStaff } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { AnnouncementBanner } from "@/modules/announcements/components/AnnouncementBanner";
import { DEFAULT_TIME_ZONE } from "@/core/dates";
import { userClient } from "@/core/auth/supabase";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { OfflineBar } from "@/modules/offline/components/OfflineBar";
import { abandonJobFile, prepareJobFile } from "@/app/(staff)/jobs/actions";

export const dynamic = "force-dynamic";

export default async function FieldLayout({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  const db = await userClient();
  const [{ data }, { data: landing }] = await Promise.all([
    db.from("tenant_settings").select("time_zone").eq("tenant_id", me.tenantId).maybeSingle(),
    db.rpc("my_landing_path"),
  ]);
  return (
    <FieldShell
      homeHref={typeof landing === "string" ? landing : "/field"}
      account={
        <>
          <UserMenu name={me.fullName} profileHref="/me" signInPath="/sign-in" />
          <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/sign-in" />
        </>
      }
    >
      {/* Offline mode (Phase 3 section 15): the bar, the saved jobs and sending what waits. */}
      <OfflineBar photos={{ prepare: prepareJobFile, abandon: abandonJobFile }} />
      <AnnouncementBanner
        timeZone={data?.time_zone ?? DEFAULT_TIME_ZONE}
        listPath="/field/announcements"
      />
      {children}
    </FieldShell>
  );
}
