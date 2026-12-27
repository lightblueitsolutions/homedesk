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

  // Until the browser has told the time, the clock's place is kept with an unseen sample. When the
  // clock came in later it pushed the buttons beside it to the left, and a press made in that
  // moment landed next to its button and was lost (DL-5747). On a phone the style sheet hides it.
  if (second && !desktop) return null;
  const now = new Date(second * 1000);
  return (
    <div
      className="app-clock"
      role="timer"
      aria-label={t("shell.topbar.clock")}
      data-waiting={second ? undefined : "true"}
    >
      {showDate ? <span className="app-clock__date">{formats.date(now)}</span> : null}
      <span className="app-clock__time">{formats.time(now, { seconds: true })}</span>
    </div>
  );
}
