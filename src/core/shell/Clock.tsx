"use client";

import { useSyncExternalStore } from "react";
import { DEFAULT_TIME_ZONE } from "@/core/dates";
import { t } from "@/core/i18n";
import { formatDate, formatTime, type DateFormat, type TimeFormat } from "@/core/regional/formats";
import { useIsDesktop } from "./useIsDesktop";

function subscribeToSeconds(notify: () => void) {
  const id = window.setInterval(notify, 1000);
  return () => window.clearInterval(id);
}
const currentSecond = () => Math.floor(Date.now() / 1000);

export interface ClockSettings {
  /** The open branch's time zone, else the company's (standard 9.4); never the browser's. */
  timeZone: string;
  timeFormat: TimeFormat;
  dateFormat: DateFormat;
  /** The company's "Show the date beside the clock" (standard 9.4, default off). */
  showDate: boolean;
}

const FALLBACK: ClockSettings = {
  timeZone: DEFAULT_TIME_ZONE,
  timeFormat: "12h",
  dateFormat: "D MMM YYYY",
  showDate: true,
};

/**
 * Live clock with seconds, ticking in the browser with no server calls. Time zone and formats come
 * from the open branch, else the company (standard 9.4). Desktop only: it does not render or tick
 * on phones (Ibrahim's answer 7, 12 Dec 2026, a recorded exception).
 */
export function Clock({ settings = FALLBACK }: { settings?: ClockSettings }) {
  const desktop = useIsDesktop();
  // 0 on the server and during hydration, so the first paint matches and then fills in.
  const second = useSyncExternalStore(subscribeToSeconds, currentSecond, () => 0);

  if (!desktop) return null;
  const now = second ? new Date(second * 1000) : null;
  return (
    <div
      className="app-clock"
      role="timer"
      aria-label={t("shell.topbar.clock")}
      data-time-zone={settings.timeZone}
    >
      {settings.showDate ? (
        <span className="app-clock__date">{now ? formatDate(now, settings) : ""}</span>
      ) : null}
      <span className="app-clock__time">
        {now ? formatTime(now, settings, { seconds: true }) : ""}
      </span>
    </div>
  );
}
