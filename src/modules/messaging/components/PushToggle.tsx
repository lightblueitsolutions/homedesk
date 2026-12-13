"use client";

import { useEffect, useState } from "react";
import { Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import "./messaging.css";

type Status = "loading" | "unsupported" | "not_set_up" | "company_off" | "ready";

const fromB64url = (s: string) => {
  const b = atob(
    s
      .replace(/-/g, "+")
      .replace(/_/g, "/")
      .padEnd(Math.ceil(s.length / 4) * 4, "="),
  );
  return Uint8Array.from(b, (c) => c.charCodeAt(0));
};

const isIphone = () =>
  typeof navigator !== "undefined" &&
  /iPhone|iPad|iPod/.test(navigator.userAgent) &&
  !(window.matchMedia?.("(display-mode: standalone)").matches ?? false);

/**
 * "Push notifications on this device" (Phase 1 section 11.4): each person switches push on per
 * device in My profile. On iPhone, push works only after "Add to Home Screen", so the hint says so.
 */
export function PushToggle() {
  const [status, setStatus] = useState<Status>("loading");
  const [key, setKey] = useState<string | null>(null);
  const [on, setOn] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [iphone, setIphone] = useState(false);

  useEffect(() => {
    let alive = true;
    void (async () => {
      setIphone(isIphone());
      if (
        !("serviceWorker" in navigator) ||
        !("PushManager" in window) ||
        !("Notification" in window)
      ) {
        if (alive) setStatus("unsupported");
        return;
      }
      try {
        const res = await fetch("/api/notifications/push", { cache: "no-store" });
        const body = (await res.json()) as { publicKey: string | null; companyOff?: boolean };
        if (!alive) return;
        if (body.companyOff) {
          setStatus("company_off");
          return;
        }
        if (!body.publicKey) {
          setStatus("not_set_up");
          return;
        }
        setKey(body.publicKey);
        const reg = await navigator.serviceWorker.getRegistration("/");
        const sub = await reg?.pushManager.getSubscription();
        if (alive) {
          setOn(Boolean(sub) && Notification.permission === "granted");
          setStatus("ready");
        }
      } catch {
        if (alive) setStatus("not_set_up");
      }
    })();
    return () => {
      alive = false;
    };
  }, []);

  const send = async (sub: PushSubscription, enabled: boolean) => {
    const json = sub.toJSON() as { endpoint?: string; keys?: { p256dh?: string; auth?: string } };
    const res = await fetch("/api/notifications/push", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        endpoint: json.endpoint,
        p256dh: json.keys?.p256dh,
        auth: json.keys?.auth,
        enabled,
      }),
    });
    return res.ok;
  };

  const change = async (next: boolean) => {
    if (!key) return;
    setBusy(true);
    setMessage(null);
    try {
      if (next) {
        const permission = await Notification.requestPermission();
        if (permission !== "granted") {
          setMessage(t("messaging.push.blocked"));
          setBusy(false);
          return;
        }
        const reg = await navigator.serviceWorker.register("/sw.js", { scope: "/" });
        await navigator.serviceWorker.ready;
        const sub =
          (await reg.pushManager.getSubscription()) ??
          (await reg.pushManager.subscribe({
            userVisibleOnly: true,
            applicationServerKey: fromB64url(key),
          }));
        if (!(await send(sub, true))) throw new Error("register");
        setOn(true);
        setMessage(t("messaging.push.on"));
      } else {
        const reg = await navigator.serviceWorker.getRegistration("/");
        const sub = await reg?.pushManager.getSubscription();
        if (sub) {
          await send(sub, false);
          await sub.unsubscribe();
        }
        setOn(false);
        setMessage(t("messaging.push.off"));
      }
    } catch {
      setMessage(t("messaging.push.failed"));
    }
    setBusy(false);
  };

  return (
    <div style={{ display: "grid", gap: "var(--space-3)" }}>
      <Toggle
        checked={on}
        disabled={status !== "ready" || busy}
        onChange={(next) => void change(next)}
        label={t("messaging.push.label")}
        hint={t("messaging.push.hint")}
      />
      {status === "not_set_up" ? <p className="msg-muted">{t("messaging.push.notSetUp")}</p> : null}
      {status === "company_off" ? (
        <p className="msg-muted">{t("messaging.push.companyOff")}</p>
      ) : null}
      {status === "unsupported" && !iphone ? (
        <p className="msg-muted">{t("messaging.push.notSupported")}</p>
      ) : null}
      {iphone ? <p className="msg-note">{t("messaging.push.iphoneHint")}</p> : null}
      {message ? (
        <p className="msg-muted" role="status">
          {message}
        </p>
      ) : null}
    </div>
  );
}
