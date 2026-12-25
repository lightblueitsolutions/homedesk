"use client";

import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { formatElapsed } from "../model";

/**
 * One ticking clock for the whole screen, set to the database's time. Every timer reads it, so
 * hundreds of timers cost one update a second, and a computer clock that is a few minutes wrong
 * does not make leads look older or newer than they are.
 */
const NowCtx = createContext<number>(0);

export function ServerClock({ serverTime, children }: { serverTime: string; children: ReactNode }) {
  // Starts at the database's time; each tick adds how far this computer's clock has moved since.
  const offset = useRef<number | null>(null);
  const [now, setNow] = useState(() => new Date(serverTime).getTime());
  useEffect(() => {
    offset.current = new Date(serverTime).getTime() - Date.now();
  }, [serverTime]);
  useEffect(() => {
    const id = window.setInterval(() => setNow(Date.now() + (offset.current ?? 0)), 1000);
    return () => window.clearInterval(id);
  }, []);
  return <NowCtx.Provider value={now}>{children}</NowCtx.Provider>;
}

export function useServerNow(): number {
  return useContext(NowCtx);
}

/** Time since a moment, ticking every second: "12m 05s". With `until` it stands still at that moment. */
export function LiveTimer({
  since,
  until,
  label,
  className,
}: {
  since: string;
  until?: string | null;
  label: string;
  className?: string;
}) {
  const now = useServerNow();
  const value = formatElapsed(
    (until ? new Date(until).getTime() : now) - new Date(since).getTime(),
  );
  return (
    <span className={className ?? "jobs-timer"} title={label}>
      <span className="jobs-timer__label">{label}</span>
      <span className="jobs-timer__value" suppressHydrationWarning>
        {value}
      </span>
    </span>
  );
}

/**
 * The two timers of an order: since it was entered and since its last stage change. Once the order
 * is completed or cancelled nothing goes on running: one figure says how long it took (DL-5403).
 */
export function OrderTimers({
  enteredAt,
  stageChangedAt,
  endedAt,
  stageLabel,
  className,
}: {
  enteredAt: string;
  stageChangedAt: string;
  endedAt: string | null;
  stageLabel?: string;
  className?: string;
}) {
  if (endedAt)
    return (
      <LiveTimer
        since={enteredAt}
        until={endedAt}
        label={t("jobs.card.totalTime")}
        className={className}
      />
    );
  return (
    <>
      <LiveTimer since={enteredAt} label={t("jobs.card.sinceEntry")} className={className} />
      <LiveTimer
        since={stageChangedAt}
        label={stageLabel ?? t("jobs.card.inStage")}
        className={className}
      />
    </>
  );
}
