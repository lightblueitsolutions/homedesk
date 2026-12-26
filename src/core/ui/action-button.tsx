"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { flashSavedTick, saveScopeOf } from "./saved-tick";
import "./feel.css";

/**
 * A button that answers at once (standard 8.1 section 25.4).
 *
 * - Pressed state: the shared button press (look.css) on every tap.
 * - Busy: the moment it is pressed it shows a small spinner and "Saving…" (or `busyLabel`), is
 *   disabled, and a second press does nothing. With the one-time key of the save (standard 1.3)
 *   that stops double saves.
 * - Done: the button itself reads "Saved" (or `doneLabel`) with a tick, a small green tick appears
 *   at the top right of its card (saved-tick.ts), then the button is back to normal after a moment,
 *   or at once when a box in that card is changed again. There is no separate "Saved." note beside
 *   the button (Ibrahim, 20 Dec 2026).
 *
 * Two ways to use it:
 *   <ActionButton onAction={async () => { await save(); }}>Save</ActionButton>
 *     the button tracks the work itself. Show errors inside onAction (for example with
 *     toast.error); a thrown error only ends the busy state, without the done tick;
 *   <ActionButton type="submit" busy={pending}>Save</ActionButton>
 *     the screen already knows when it is busy (a form action, useTransition).
 *
 * When the server can refuse a save without throwing (it answers { ok: false }), pass `done`: true
 * only when the save worked. The button then shows "Saved" only for a real save, either way.
 *
 * Same look as Button (design system classes), so it drops in beside it.
 */
export interface ActionButtonProps {
  children: ReactNode;
  onAction?: () => Promise<unknown> | unknown;
  /** Busy state controlled by the screen. */
  busy?: boolean;
  /**
   * True when the last save worked (the screen's own "saved" flag). Given, the done state shows
   * only when it is true: when it turns true, or when the button stops being busy while it is true.
   * Turning it false (the screen was edited again) ends the done state.
   */
  done?: boolean;
  busyLabel?: string;
  /** false: no done state (for example when the page changes after the action). */
  doneLabel?: string | false;
  variant?: "primary" | "secondary" | "ghost" | "danger";
  size?: "sm" | "md" | "lg";
  type?: "button" | "submit" | "reset";
  form?: string;
  disabled?: boolean;
  fullWidth?: boolean;
  icon?: ReactNode;
  title?: string;
  /**
   * Set it on a button that removes, cancels or pays with no question in between: a press made
   * before the page is ready is then not kept and given later (DL-5936). Better: ask first.
   */
  actsAtOnce?: boolean;
  className?: string;
  "aria-label"?: string;
}

/** How long the done state stays before the button is back to normal. */
export const DONE_MS = 2_000;

export function ActionButton({
  children,
  onAction,
  busy: busyProp,
  done: doneProp,
  busyLabel,
  doneLabel,
  variant = "secondary",
  size = "md",
  type = "button",
  form,
  disabled,
  fullWidth,
  icon,
  title,
  actsAtOnce,
  className,
  "aria-label": ariaLabel,
}: ActionButtonProps) {
  const [ownBusy, setOwnBusy] = useState(false);
  const [ownDone, setOwnDone] = useState(false);
  const running = useRef(false);
  const mounted = useRef(true);
  const wasBusy = useRef(false);
  const wasDone = useRef(Boolean(doneProp));
  const btn = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  const busy = Boolean(busyProp) || ownBusy;

  // The screen says whether the save worked: done starts when the work ends with done true, or
  // when done turns true; it ends when done turns false (the screen was edited again).
  useEffect(() => {
    if (doneProp === undefined) {
      wasBusy.current = busy;
      return;
    }
    const doneNow = Boolean(doneProp);
    if (doneNow && !busy && (wasBusy.current || !wasDone.current)) setOwnDone(true);
    if (!doneNow && wasDone.current) setOwnDone(false);
    wasBusy.current = busy;
    wasDone.current = doneNow;
  }, [busy, doneProp]);

  const showDone = !busy && ownDone && doneLabel !== false;

  // Done: the green tick at the top right of the card; back to normal after a moment, or at once
  // when a box in the same card is changed.
  useEffect(() => {
    if (!ownDone) return;
    if (doneLabel !== false) flashSavedTick(btn.current);
    const id = window.setTimeout(() => mounted.current && setOwnDone(false), DONE_MS);
    const scope = saveScopeOf(btn.current);
    const edited = (e: Event) => {
      if (e.target instanceof Node && btn.current?.contains(e.target)) return;
      if (mounted.current) setOwnDone(false);
    };
    scope?.addEventListener("input", edited);
    scope?.addEventListener("change", edited);
    return () => {
      window.clearTimeout(id);
      scope?.removeEventListener("input", edited);
      scope?.removeEventListener("change", edited);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps -- runs once per done state
  }, [ownDone]);

  async function handle() {
    if (!onAction || running.current) return;
    running.current = true;
    setOwnDone(false);
    setOwnBusy(true);
    let ok = false;
    try {
      await onAction();
      ok = true;
    } finally {
      running.current = false;
      if (mounted.current) {
        setOwnBusy(false);
        // With `done` given, the screen decides (effect above); otherwise a finished action is done.
        if (ok && doneProp === undefined) setOwnDone(true);
      }
    }
  }

  const cls = [
    "hd-btn hd-focusable hd-action-btn",
    `hd-btn--${variant}`,
    size !== "md" ? `hd-btn--${size}` : "",
    fullWidth ? "hd-btn--full" : "",
    className ?? "",
  ]
    .filter(Boolean)
    .join(" ");

  return (
    <button
      ref={btn}
      type={type}
      form={form}
      className={cls}
      disabled={disabled || busy}
      aria-busy={busy || undefined}
      aria-label={ariaLabel}
      title={title}
      data-acts-at-once={actsAtOnce ? "" : undefined}
      data-state={busy ? "busy" : showDone ? "done" : "idle"}
      onClick={
        onAction
          ? (e) => {
              if (type === "submit") e.preventDefault();
              void handle().catch(() => {
                /* the caller shows its own error; the button is back to normal */
              });
            }
          : undefined
      }
    >
      {busy ? (
        <span className="hd-btn__icon">
          <span className="hd-action-btn__spinner" aria-hidden="true" />
        </span>
      ) : showDone ? (
        <span className="hd-btn__icon">
          <svg className="hd-action-btn__check" viewBox="0 0 16 16" aria-hidden="true">
            <path d="M3 8.5l3 3 7-7" fill="none" stroke="currentColor" strokeWidth="2" />
          </svg>
        </span>
      ) : icon ? (
        <span className="hd-btn__icon">{icon}</span>
      ) : null}
      <span aria-live="polite">
        {busy
          ? (busyLabel ?? t("core.feel.saving"))
          : showDone
            ? (doneLabel ?? t("core.feel.saved"))
            : children}
      </span>
    </button>
  );
}
