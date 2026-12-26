"use client";

import { useSyncExternalStore } from "react";
import { t } from "@/core/i18n";
import { useIsDesktop } from "./useIsDesktop";
import { useFormats } from "@/core/regional/RegionalProvider";

function subscribeToSeconds(notify: () => void) {
  const id = window.setInterval(notify, 1000);
  return () => window.clearInterval(id);
}
const currentSecond = () => Math.floor(Date.now() / 1000);

/**
 * Live clock with seconds, in the company's time zone and style, never the browser's. The date
 * beside it is the company's choice (standard 9.4, off for new companies). Desktop only: it does
 * not render or tick on phones.
 */
export function Clock({ showDate = false }: { showDate?: boolean }) {
  const formats = useFormats();
  const desktop = useIsDesktop();
  // 0 on the server and during hydration, so the first paint matches and then fills in.
  const second = useSyncExternalStore(subscribeToSeconds, currentSecond, () => 0);

  if (!desktop) return null;
  const now = second ? new Date(second * 1000) : null;
  return (
    <div className="app-clock" role="timer" aria-label={t("shell.topbar.clock")}>
      {showDate ? <span className="app-clock__date">{now ? formats.date(now) : ""}</span> : null}
      <span className="app-clock__time">{now ? formats.time(now, { seconds: true }) : ""}</span>
    </div>
  );
}
