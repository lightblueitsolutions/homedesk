"use client";

import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from "react";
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

/** Time since a moment, ticking every second: "12m 05s". */
export function LiveTimer({
  since,
  label,
  className,
}: {
  since: string;
  label: string;
  className?: string;
}) {
  const now = useServerNow();
  const value = formatElapsed(now - new Date(since).getTime());
  return (
    <span className={className ?? "jobs-timer"} title={label}>
      <span className="jobs-timer__label">{label}</span>
      <span className="jobs-timer__value" suppressHydrationWarning>
        {value}
      </span>
    </span>
  );
}
