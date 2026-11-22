"use client";

import { useEffect, useState } from "react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { CURRENT_BUILD_ID, VERSION_POLL_MS, isNewVersion } from "./version";

/** Appears when a newer deployment is live. Checks every minute and when the app returns to view. */
export function UpdateBanner() {
  const [available, setAvailable] = useState(false);

  useEffect(() => {
    let stopped = false;
    async function check() {
      try {
        const res = await fetch("/api/version", { cache: "no-store" });
        if (!res.ok) return;
        const body = (await res.json()) as { id?: string };
        if (!stopped && isNewVersion(CURRENT_BUILD_ID, body.id)) setAvailable(true);
      } catch {
        // Offline or a brief network drop: try again at the next check.
      }
    }
    const timer = window.setInterval(check, VERSION_POLL_MS);
    const onVisible = () => document.visibilityState === "visible" && check();
    document.addEventListener("visibilitychange", onVisible);
    window.addEventListener("online", check);
    return () => {
      stopped = true;
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
      window.removeEventListener("online", check);
    };
  }, []);

  if (!available) return null;
  return (
    <div className="app-update" role="status">
      <span>{t("shell.update.message")}</span>
      <Button variant="primary" size="sm" onClick={() => window.location.reload()}>
        {t("shell.update.action")}
      </Button>
    </div>
  );
}
