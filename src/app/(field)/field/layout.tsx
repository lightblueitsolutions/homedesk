import type { ReactNode } from "react";
import { FieldShell } from "@/core/shell/FieldShell";
import { requireStaff } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { AnnouncementBanner } from "@/modules/announcements/components/AnnouncementBanner";
import { DEFAULT_TIME_ZONE } from "@/core/dates";
import { userClient } from "@/core/auth/supabase";
import { UserMenu } from "@/modules/access/ui/UserMenu";

export const dynamic = "force-dynamic";

export default async function FieldLayout({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  const { data } = await (
    await userClient()
  )
    .from("tenant_settings")
    .select("time_zone")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  return (
    <FieldShell
      account={
        <>
          <UserMenu name={me.fullName} profileHref="/me" signInPath="/sign-in" />
          <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/sign-in" />
        </>
      }
    >
      <AnnouncementBanner
        timeZone={data?.time_zone ?? DEFAULT_TIME_ZONE}
        listPath="/field/announcements"
      />
      {children}
    </FieldShell>
  );
}
