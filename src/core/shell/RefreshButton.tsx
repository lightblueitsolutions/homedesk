"use client";

import { useState } from "react";
import { RefreshCw } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";

/** Home-screen web apps have no browser refresh, so the app carries its own. */
export function RefreshButton() {
  const [busy, setBusy] = useState(false);
  return (
    <Button
      variant="ghost"
      size="md"
      title={busy ? t("shell.topbar.refreshing") : t("shell.topbar.refresh")}
      icon={<RefreshCw size={16} className={busy ? "app-spin" : undefined} />}
      onClick={() => {
        setBusy(true);
        window.location.reload();
      }}
    />
  );
}
