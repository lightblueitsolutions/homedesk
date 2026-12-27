"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { Button, Dialog } from "@/core/ui";
import { t } from "@/core/i18n";
import { postJson } from "./post";
import { signOutHere } from "./sign-out";
import { prepareSignOut } from "@/modules/offline/sync";

const WARN_SECONDS = 60;
const HEARTBEAT_EVERY_MS = 60_000;
const STORAGE_KEY = "hd.lastActivity";

/**
 * Idle sign-out (Phase 1 section 4.4): after the tenant's idle minutes with no activity on any
 * HomeDesk tab, the session ends; a warning shows 60 seconds before. Activity in one tab keeps the
 * others signed in. The server keeps its own idle clock (heartbeats) and the database refuses an
 * idle session even if this screen is closed or tampered with.
 */
export function IdleWatcher({
  idleMinutes,
  signInPath,
}: {
  idleMinutes: number;
  signInPath: string;
}) {
  const idleMs = Math.max(5, idleMinutes) * 60_000;
  const lastLocal = useRef(0); // set on mount by markActive()
  const lastBeat = useRef(0);
  const [secondsLeft, setSecondsLeft] = useState<number | null>(null);
  const ending = useRef(false);

  const lastActivity = useCallback(() => {
    let shared = 0;
    try {
      shared = Number(window.localStorage.getItem(STORAGE_KEY) ?? 0);
    } catch {
      shared = 0;
    }
    return Math.max(lastLocal.current, shared);
  }, []);

  const end = useCallback(
    async (reason: "idle" | "signed_out") => {
      if (ending.current) return;
      ending.current = true;
      if (reason === "signed_out") {
        ending.current = await signOutHere(signInPath);
        return;
      }
      // Nobody is at this screen: it goes away whether or not the server could be told. The server
      // ends an idle session by its own clock.
      await prepareSignOut();
      await postJson("/api/auth/sign-out", { reason });
      window.location.replace(`${signInPath}?reason=${reason}`);
    },
    [signInPath],
  );

  const beat = useCallback(async () => {
    lastBeat.current = Date.now();
    const res = await postJson("/api/auth/heartbeat", {});
    // A suspended company's open screens move to the page that says why (DL-3360).
    // One whose role now asks for a second step moves to the page that asks for it (DL-5943).
    if (res.status === 401)
      window.location.replace(
        res.data.error === "company_suspended"
          ? "/suspended"
          : res.data.second_step === true
            ? "/sign-in/code"
            : signInPath,
      );
  }, [signInPath]);

  const markActive = useCallback(() => {
    const now = Date.now();
    lastLocal.current = now;
    try {
      window.localStorage.setItem(STORAGE_KEY, String(now));
    } catch {
      /* private mode: this tab still counts */
    }
    if (now - lastBeat.current > HEARTBEAT_EVERY_MS) void beat();
  }, [beat]);

  useEffect(() => {
    const events = ["pointerdown", "keydown", "wheel", "touchstart", "scroll"] as const;
    for (const e of events) window.addEventListener(e, markActive, { passive: true });
    markActive();
    const timer = window.setInterval(() => {
      const left = idleMs - (Date.now() - lastActivity());
      if (left <= 0) void end("idle");
      else if (left <= WARN_SECONDS * 1000) setSecondsLeft(Math.ceil(left / 1000));
      else setSecondsLeft(null);
    }, 1000);
    return () => {
      for (const e of events) window.removeEventListener(e, markActive);
      window.clearInterval(timer);
    };
  }, [idleMs, lastActivity, markActive, end]);

  return (
    <Dialog
      open={secondsLeft !== null}
      title={t("access.session.idleTitle")}
      description={t("access.session.idleBody", { seconds: secondsLeft ?? 0 })}
      onClose={markActive}
      footer={
        <>
          <Button variant="secondary" onClick={() => void end("signed_out")}>
            {t("access.session.signOut")}
          </Button>
          <Button variant="primary" onClick={markActive}>
            {t("access.session.stay")}
          </Button>
        </>
      }
    />
  );
}
