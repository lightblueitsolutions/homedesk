"use client";

import { useEffect, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { startTracker, trackerPermission, trackerStatus } from "../native";

export type AppTracking = "off" | "starting" | "on" | "permission" | "failed";

/**
 * Inside the Android driver app: hands the job to the phone's own tracker (every 30 seconds, also
 * with the screen locked or the app closed). The page asks the server for an upload pass, which the
 * database gives only to the job's tracked person while the job is in progress (DL-4204). The
 * tracker stops itself when the server says the job ended or the person signed out.
 */
export function useDriverAppTracking(
  job: { id: string; number: string },
  active: boolean,
  onStopped: () => void,
): { state: AppTracking; queued: number } {
  const [state, setState] = useState<AppTracking>("off");
  const [queued, setQueued] = useState(0);
  const stoppedRef = useRef(onStopped);
  useEffect(() => {
    stoppedRef.current = onStopped;
  }, [onStopped]);

  useEffect(() => {
    if (!active) return;
    let cancelled = false;
    let timer = 0;
    const begin = async () => {
      const permission = await trackerPermission();
      if (cancelled) return;
      if (!permission || permission.location === "denied" || permission.location === "unknown") {
        setState("permission");
        return;
      }
      const now = await trackerStatus();
      if (cancelled) return;
      if (!(now?.running && now.jobId === job.id)) {
        setState("starting");
        try {
          const res = await fetch("/api/driver-app/pass", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ jobId: job.id }),
            cache: "no-store",
          });
          const body = (await res.json().catch(() => ({}))) as {
            pass?: string;
            uploadUrl?: string;
            intervalSeconds?: number;
          };
          if (cancelled) return;
          if (!res.ok || !body.pass || !body.uploadUrl) {
            setState(res.status === 403 ? "off" : "failed");
            return;
          }
          await startTracker({
            pass: body.pass,
            jobId: job.id,
            uploadUrl: body.uploadUrl,
            intervalSeconds: body.intervalSeconds ?? 30,
            notificationTitle: t("driverApp.tracking.notificationTitle"),
            notificationText: t("driverApp.tracking.notificationText", { number: job.number }),
          });
        } catch {
          if (!cancelled) setState("failed");
          return;
        }
      }
      if (!cancelled) setState("on");
      // Watch the tracker: it stops itself when the job ends or the person is signed out.
      timer = window.setInterval(async () => {
        const s = await trackerStatus();
        if (cancelled || !s) return;
        setQueued(s.queued);
        if (!s.running || s.jobId !== job.id) {
          window.clearInterval(timer);
          setState("off");
          stoppedRef.current();
        }
      }, 15_000);
    };
    void begin();
    return () => {
      cancelled = true;
      window.clearInterval(timer);
    };
  }, [active, job.id, job.number]);

  return { state, queued };
}
