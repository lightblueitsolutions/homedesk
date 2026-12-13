"use client";

import { useEffect, useState } from "react";
import { usePathname } from "next/navigation";
import { Button, Dialog } from "@/core/ui";
import { t } from "@/core/i18n";
import { CURRENT_BUILD_ID, VERSION_POLL_MS, isNewVersion } from "./version";
import { clearUnsavedChanges, hasUnsavedChanges, watchUnsavedChanges } from "./unsaved";

/**
 * Appears when a newer deployment is live (standard 6.1 section 9.6). Checks once when the page
 * loads, every minute, when the app returns to view and when the network comes back. Never reloads
 * by itself: only the person's click does, and with unsaved typing it asks first.
 */
export function UpdateBanner() {
  const [available, setAvailable] = useState(false);
  const [asking, setAsking] = useState(false);
  const pathname = usePathname();

  useEffect(() => {
    watchUnsavedChanges();
  }, []);
  // Another page is open: what was typed on the last one was saved or left behind.
  useEffect(() => {
    clearUnsavedChanges();
  }, [pathname]);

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
    // At once on load (a page reopened from the browser's memory may be old), then every minute.
    const first = window.setTimeout(check, 0);
    const timer = window.setInterval(check, VERSION_POLL_MS);
    const onVisible = () => document.visibilityState === "visible" && check();
    document.addEventListener("visibilitychange", onVisible);
    window.addEventListener("online", check);
    return () => {
      stopped = true;
      window.clearTimeout(first);
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
      window.removeEventListener("online", check);
    };
  }, []);

  if (!available) return null;
  const update = () => window.location.reload();
  return (
    <div className="app-update" role="status">
      <span className="app-update__text">{t("shell.update.message")}</span>
      <Button
        variant="primary"
        size="sm"
        onClick={() => (hasUnsavedChanges() ? setAsking(true) : update())}
      >
        {t("shell.update.action")}
      </Button>
      <Dialog
        open={asking}
        title={t("shell.update.unsavedTitle")}
        description={t("shell.update.unsavedBody")}
        onClose={() => setAsking(false)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setAsking(false)}>
              {t("shell.update.unsavedStay")}
            </Button>
            <Button variant="primary" onClick={update}>
              {t("shell.update.unsavedGo")}
            </Button>
          </>
        }
      />
    </div>
  );
}
