import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { userClient } from "@/core/auth/supabase";
import { OfflineWipe } from "@/modules/offline/components/OfflineWipe";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { parseSuspendedPage } from "@/modules/access/suspended/model";
import { SuspendedScreen } from "@/modules/access/suspended/SuspendedScreen";

export const metadata: Metadata = {
  title: `${t("access.suspended.title")} · ${t("shell.product.name")}`,
};

/**
 * "Subscription suspended" (standard 6.1 section 2.6, DL-3360): the only page a suspended
 * company's people can open. The database decides who gets it; anyone else goes back to "/",
 * where the gate sends them on (signed in normally, or signed out).
 */
export default async function SuspendedPage() {
  const db = await userClient();
  const { data, error } = await db.rpc("my_suspended_company");
  const page = error ? null : parseSuspendedPage(data);
  if (!page) redirect("/");
  return (
    <AuthFrame title={t("access.suspended.title")} subtitle={page.company}>
      {/* As on the sign-in screen: jobs saved on this phone go, changes not yet sent stay. */}
      <OfflineWipe when="suspended" />
      <SuspendedScreen page={page} />
    </AuthFrame>
  );
}
