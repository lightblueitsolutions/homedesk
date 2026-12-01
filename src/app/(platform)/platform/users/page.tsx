import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireSuperAdmin } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadPlatformUsers } from "@/modules/platform/server/data";
import { PlatformUsersScreen } from "@/modules/platform/ui/PlatformUsersScreen";

export const metadata: Metadata = {
  title: `${t("platform.users.title")} · ${t("shell.product.name")}`,
};

/** Platform users (Phase 4 section 3.2): Super admins and Support users. Super admin only. */
export default async function PlatformUsersPage() {
  const me = await requireSuperAdmin();
  const users = await loadPlatformUsers(await userClient());
  return (
    <>
      <header>
        <h1 className="platform-h1">{t("platform.users.title")}</h1>
        <p className="pc-muted">{t("platform.users.intro")}</p>
      </header>
      {users === null ? (
        <p role="alert">{t("platform.users.loadError")}</p>
      ) : (
        <PlatformUsersScreen users={users} myUserId={me.userId} />
      )}
    </>
  );
}
