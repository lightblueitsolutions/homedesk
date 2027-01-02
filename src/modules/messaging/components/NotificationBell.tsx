"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { usePathname, useRouter } from "next/navigation";
import { Bell } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import {
  ALERT_EVENTS,
  agoKey,
  fieldLink,
  safeLinkPath,
  soundToPlay,
  type BellItem,
} from "../model";
import {
  deviceSoundPref,
  playSound,
  setDeviceSoundPref,
  soundSupported,
  unlockOnFirstGesture,
} from "../sound/player";
import { dismissedAlerts, keepDismissedAlerts } from "../dismissed";
import "./messaging.css";
import { useSoftRefresh } from "@/core/shell/soft-refresh";

/** How often a screen on view asks for new notifications (and lets the server send due pushes). */
export const BELL_POLL_MS = 20_000;

/**
 * How often a hidden tab asks. It never stops, so a pending lead still rings and alerts while
 * HomeDesk is in the background (slow-clicks audit, DL-2831).
 */
export const BELL_HIDDEN_POLL_MS = 30_000;

/** The wait before the bell's next check: 20 seconds on view, 30 seconds in a hidden tab. */
export function bellDelay(visibility: DocumentVisibilityState): number {
  return visibility === "hidden" ? BELL_HIDDEN_POLL_MS : BELL_POLL_MS;
}

/**
 * The bell in the top bar (Phase 1 section 11.4): unread count, the last 50 notifications, tap
 * opens the record. A new pending lead also shows a prominent alert at the top of every screen
 * until opened or dismissed (Ibrahim's requirement 5), and rings the workspace's chosen sound on
 * devices where sound is switched on (DL-175). Repeats ring through the reminder notices (DL-136).
 * `place="field"` is the same bell on the field screens: a notice opens the field page.
 */
export function NotificationBell({ place = "desk" }: { place?: "desk" | "field" }) {
  const formats = useFormats();
  const router = useRouter();
  // The workspace home shows its own pending lead alert above the board (PR 9); no second one.
  const onHome = usePathname() === "/jobs";
  const [items, setItems] = useState<BellItem[]>([]);
  // The wording of the events, fetched with the first notification.
  const [say, setSay] = useState<typeof import("../bell-text") | null>(null);
  const [unread, setUnread] = useState(0);
  const [open, setOpen] = useState(false);
  // Alerts dismissed on this device stay away on every page. The next reminder is a new
  // notification, so it shows again at its own time; the red count and the sound are untouched.
  const dismissed = useRef<Set<string>>(new Set());
  // Where the panel starts on phones (just under the bell), measured when it opens (review S6).
  const [panelTop, setPanelTop] = useState<number | null>(null);
  const [alert, setAlert] = useState<BellItem | null>(null);
  const [now, setNow] = useState(() => Date.now());
  const seen = useRef<Set<string> | null>(null);
  const box = useRef<HTMLDivElement>(null);
  // null until read after mounting; the workspace home offers sound when this device never chose.
  const [soundPref, setSoundPref] = useState<"on" | "off" | null | "unknown">("unknown");

  const load = useCallback(async () => {
    try {
      const res = await fetch("/api/notifications", { cache: "no-store" });
      if (!res.ok) return;
      const body = (await res.json()) as { items: BellItem[]; unread: number };
      if (body.items.length) setSay(await import("../bell-text"));
      setItems(body.items);
      setUnread(body.unread);
      setNow(Date.now());
      // Any unread pending lead not alerted yet (on the first load: every unread one) shows the alert.
      const away = new Set([...dismissed.current, ...dismissedAlerts()]);
      const fresh = body.items.find(
        (i) =>
          !i.read_at &&
          ALERT_EVENTS.has(i.event_key) &&
          !seen.current?.has(i.id) &&
          !away.has(i.id),
      );
      if (fresh) setAlert(fresh);
      // Dismissed in another tab of this device: it goes here too.
      else setAlert((shown) => (shown && away.has(shown.id) ? null : shown));
      const ring = soundToPlay(body.items, seen.current);
      if (ring && deviceSoundPref() === "on") playSound(ring.key, ring.volume);
      seen.current = new Set(body.items.map((i) => i.id));
    } catch {
      // Offline: try again at the next tick.
    }
  }, []);

  // The top-bar Refresh reads the bell again at once (standard 6.1 section 9.5).
  useSoftRefresh(load);

  useEffect(() => {
    let timer = window.setTimeout(function tick() {
      void load();
      timer = window.setTimeout(tick, bellDelay(document.visibilityState));
    }, 0);
    const onFocus = () => void load();
    window.addEventListener("focus", onFocus);
    return () => {
      window.clearTimeout(timer);
      window.removeEventListener("focus", onFocus);
    };
  }, [load]);

  useEffect(() => {
    const remove = unlockOnFirstGesture();
    const id = window.setTimeout(
      () => setSoundPref(soundSupported() ? deviceSoundPref() : "off"),
      0,
    );
    return () => {
      remove();
      window.clearTimeout(id);
    };
  }, []);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    const onClick = (e: MouseEvent) => {
      if (box.current && !box.current.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener("keydown", onKey);
    document.addEventListener("mousedown", onClick);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("mousedown", onClick);
    };
  }, [open]);

  const markRead = async (body: { ids: string[] } | { all: true }) => {
    try {
      await fetch("/api/notifications", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
      });
    } catch {
      // The next load shows the true state.
    }
  };

  const openItem = async (item: BellItem) => {
    setOpen(false);
    if (alert?.id === item.id) setAlert(null);
    if (!item.read_at) {
      setItems((list) =>
        list.map((i) => (i.id === item.id ? { ...i, read_at: new Date().toISOString() } : i)),
      );
      setUnread((n) => Math.max(0, n - 1));
      await markRead({ ids: [item.id] });
    }
    const link = place === "field" ? fieldLink(item) : safeLinkPath(item.link_path);
    if (link) router.push(link);
  };

  // Dismiss answers every alert waiting now, not only the one on screen: another lead's older
  // notice must not take its place on the next page.
  const dismiss = () => {
    const ids = items.filter((i) => !i.read_at && ALERT_EVENTS.has(i.event_key)).map((i) => i.id);
    dismissed.current = new Set([...dismissed.current, ...ids]);
    keepDismissedAlerts(ids);
    setAlert(null);
  };

  const textOf = (item: BellItem) => {
    if (item.custom_text) return item.custom_text;
    const said = say?.bellText(item, formats);
    return said ? t(said.key, said.vars) : null;
  };
  const label =
    unread > 0 ? t("messaging.bell.openCount", { count: unread }) : t("messaging.bell.open");

  return (
    <div className="msg-bell" ref={box}>
      <button
        type="button"
        className="msg-bell__button"
        aria-label={label}
        title={label}
        aria-expanded={open}
        aria-haspopup="true"
        onClick={(e) => {
          setPanelTop(Math.round(e.currentTarget.getBoundingClientRect().bottom + 6));
          setOpen((v) => !v);
        }}
      >
        <Bell size={20} aria-hidden="true" />
        {unread > 0 ? (
          <span className="msg-bell__count" aria-hidden="true">
            {unread > 99 ? "99+" : unread}
          </span>
        ) : null}
      </button>
      {open ? (
        <div
          className="msg-bell__panel"
          role="dialog"
          aria-label={t("messaging.bell.title")}
          style={
            panelTop === null
              ? undefined
              : ({ "--msg-panel-top": `${panelTop}px` } as React.CSSProperties)
          }
        >
          <div className="msg-bell__head">
            <h2>{t("messaging.bell.title")}</h2>
            {unread > 0 ? (
              <Button
                variant="ghost"
                size="sm"
                onClick={() => {
                  setItems((list) =>
                    list.map((i) => ({ ...i, read_at: i.read_at ?? new Date().toISOString() })),
                  );
                  setUnread(0);
                  setAlert(null);
                  void markRead({ all: true });
                }}
              >
                {t("messaging.bell.markAll")}
              </Button>
            ) : null}
          </div>
          {items.length === 0 ? (
            <p className="msg-bell__empty">{t("messaging.bell.empty")}</p>
          ) : (
            <ul className="msg-bell__list">
              {items.map((item) => {
                const ago = agoKey(item.created_at, now);
                return (
                  <li key={item.id}>
                    <button
                      type="button"
                      className="msg-bell__item"
                      data-unread={item.read_at ? "false" : "true"}
                      onClick={() => void openItem(item)}
                    >
                      <span>{textOf(item)}</span>
                      <span className="msg-bell__time">{t(ago.key, { n: ago.n })}</span>
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </div>
      ) : null}
      {onHome && soundPref === null ? (
        <div className="msg-sound-banner" role="region" aria-label={t("messaging.sound.title")}>
          <p>{t("messaging.sound.banner")}</p>
          <Button
            variant="primary"
            size="sm"
            onClick={() => {
              setDeviceSoundPref(true);
              setSoundPref("on");
            }}
          >
            {t("messaging.sound.bannerOn")}
          </Button>
          <Button
            variant="ghost"
            size="sm"
            onClick={() => {
              setDeviceSoundPref(false);
              setSoundPref("off");
            }}
          >
            {t("messaging.sound.bannerLater")}
          </Button>
        </div>
      ) : null}
      {alert && !onHome ? (
        <div className="msg-alert" role="alert">
          <p>{textOf(alert)}</p>
          <Button variant="primary" onClick={() => void openItem(alert)}>
            {t("messaging.bell.alertOpen")}
          </Button>
          <Button variant="ghost" onClick={dismiss}>
            {t("messaging.bell.alertDismiss")}
          </Button>
        </div>
      ) : null}
    </div>
  );
}
