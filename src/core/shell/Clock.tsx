"use client";

import { useSyncExternalStore } from "react";
import { DEFAULT_TIME_ZONE, formatClockTime, formatShortDate } from "@/core/dates";
import { t } from "@/core/i18n";
import { useIsDesktop } from "./useIsDesktop";

function subscribeToSeconds(notify: () => void) {
  const id = window.setInterval(notify, 1000);
  return () => window.clearInterval(id);
}
const currentSecond = () => Math.floor(Date.now() / 1000);

/** Live 12-hour clock with seconds. Desktop only: it does not render or tick on phones. */
export function Clock({ timeZone = DEFAULT_TIME_ZONE }: { timeZone?: string }) {
  const desktop = useIsDesktop();
  // 0 on the server and during hydration, so the first paint matches and then fills in.
  const second = useSyncExternalStore(subscribeToSeconds, currentSecond, () => 0);

  if (!desktop) return null;
  const now = second ? new Date(second * 1000) : null;
  return (
    <div className="app-clock" role="timer" aria-label={t("shell.topbar.clock")}>
      <span className="app-clock__date">{now ? formatShortDate(now, timeZone) : ""}</span>
      <span className="app-clock__time">{now ? formatClockTime(now, timeZone) : ""}</span>
    </div>
  );
}
