"use client";

import { useTransition } from "react";
import { useRouter } from "next/navigation";
import { RefreshCw } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { announceSoftRefresh } from "./soft-refresh";

/**
 * Home-screen web apps have no browser refresh, so the app carries its own. A soft refresh
 * (standard 6.1 section 9.5): the open page is read again from the server without reloading the
 * browser page, so typed input, open panels and the scroll position stay. Never
 * window.location.reload().
 */
export function RefreshButton() {
  const router = useRouter();
  const [busy, start] = useTransition();
  return (
    <Button
      variant="ghost"
      size="md"
      title={busy ? t("shell.topbar.refreshing") : t("shell.topbar.refresh")}
      icon={<RefreshCw size={16} className={busy ? "app-spin" : undefined} />}
      onClick={() => {
        announceSoftRefresh();
        start(() => router.refresh());
      }}
    />
  );
}
