"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import { t } from "@/core/i18n";
import "./feel.css";

/**
 * A button that answers at once (standard 8.1 section 25.4).
 *
 * - Pressed state: the shared button press (look.css) on every tap.
 * - Busy: the moment it is pressed it shows a small spinner and "Saving…" (or `busyLabel`), is
 *   disabled, and a second press does nothing. With the one-time key of the save (standard 1.3)
 *   that stops double saves.
 * - Done: a short tick and "Saved" (or `doneLabel`), then back to normal.
 *
 * Two ways to use it:
 *   <ActionButton onAction={async () => { await save(); }}>Save</ActionButton>
 *     the button tracks the work itself. Show errors inside onAction (for example with
 *     toast.error); a thrown error only ends the busy state, without the done tick;
 *   <ActionButton type="submit" busy={pending}>Save</ActionButton>
 *     the screen already knows when it is busy (a form action, useTransition).
 *
 * Same look as Button (design system classes), so it drops in beside it.
 */
export interface ActionButtonProps {
  children: ReactNode;
  onAction?: () => Promise<unknown> | unknown;
  /** Busy state controlled by the screen. */
  busy?: boolean;
  /** Set true for a moment after a controlled save worked, to show the done state. */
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
  className?: string;
  "aria-label"?: string;
}

/** How long the done state stays before the button is back to normal. */
export const DONE_MS = 1_200;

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
  className,
  "aria-label": ariaLabel,
}: ActionButtonProps) {
  const [ownBusy, setOwnBusy] = useState(false);
  const [ownDone, setOwnDone] = useState(false);
  const running = useRef(false);
  const mounted = useRef(true);
  const wasBusy = useRef(false);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  const busy = Boolean(busyProp) || ownBusy;

  // Controlled: busy going back to false means the work finished; show done if asked.
  useEffect(() => {
    if (busyProp === undefined) return;
    if (wasBusy.current && !busyProp && doneProp) setOwnDone(true);
    wasBusy.current = Boolean(busyProp);
  }, [busyProp, doneProp]);

  useEffect(() => {
    if (!ownDone) return;
    const id = window.setTimeout(() => mounted.current && setOwnDone(false), DONE_MS);
    return () => window.clearTimeout(id);
  }, [ownDone]);

  const showDone = !busy && ownDone && doneLabel !== false;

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
        if (ok) setOwnDone(true);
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
      type={type}
      form={form}
      className={cls}
      disabled={disabled || busy}
      aria-busy={busy || undefined}
      aria-label={ariaLabel}
      title={title}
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
