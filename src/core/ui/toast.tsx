"use client";

import { useEffect, useSyncExternalStore } from "react";
import { t } from "@/core/i18n";
import "./feel.css";

/**
 * The one layer for short messages (standard 8.1 sections 25.2, 25.4 and 25.5). Messages float
 * over the page (bottom centre on phones, bottom right on wide screens) and never push content.
 * <Toaster /> is mounted once in the root layout; any screen calls:
 *
 *   toast.success(t("…saved"));
 *   toast.error(t("…failed"), { action: { label: t("core.feel.retry"), run: retry } });
 *
 * Success and info messages leave by themselves after a few seconds; errors stay until closed or
 * acted on, so nobody misses them. In-page alerts that must sit inside the layout use AlertSlot,
 * which keeps its space whether or not a message shows.
 */
export type ToastTone = "info" | "success" | "danger";
export interface ToastAction {
  label: string;
  run: () => void | Promise<void>;
}
export interface ToastItem {
  id: number;
  message: string;
  tone: ToastTone;
  action?: ToastAction;
  /** Milliseconds; 0 stays until closed. */
  duration: number;
  /** Called when the message is closed by the person (not when it leaves by itself). */
  onClose?: () => void;
}
export interface ToastOptions {
  action?: ToastAction;
  duration?: number;
  onClose?: () => void;
}

const MAX = 3;
export const TOAST_MS = 4_000;

let items: ToastItem[] = [];
let seq = 0;
const listeners = new Set<() => void>();
const emit = () => listeners.forEach((l) => l());

function push(message: string, tone: ToastTone, opts: ToastOptions = {}) {
  seq += 1;
  const item: ToastItem = {
    id: seq,
    message,
    tone,
    action: opts.action,
    duration: opts.duration ?? (tone === "danger" ? 0 : TOAST_MS),
    onClose: opts.onClose,
  };
  items = [...items, item].slice(-MAX);
  emit();
  return item.id;
}

export const toast = {
  info: (message: string, opts?: ToastOptions) => push(message, "info", opts),
  success: (message: string, opts?: ToastOptions) => push(message, "success", opts),
  error: (message: string, opts?: ToastOptions) => push(message, "danger", opts),
  dismiss(id: number) {
    const next = items.filter((i) => i.id !== id);
    if (next.length !== items.length) {
      items = next;
      emit();
    }
  },
  /** For tests. */
  clear() {
    items = [];
    emit();
  },
};

function subscribe(l: () => void) {
  listeners.add(l);
  return () => listeners.delete(l);
}
const snapshot = () => items;
const empty: ToastItem[] = [];

function ToastView({ item }: { item: ToastItem }) {
  useEffect(() => {
    if (!item.duration) return;
    const id = window.setTimeout(() => toast.dismiss(item.id), item.duration);
    return () => window.clearTimeout(id);
  }, [item.id, item.duration]);

  return (
    <div
      className="hd-toast"
      data-tone={item.tone}
      role={item.tone === "danger" ? "alert" : "status"}
    >
      <span className="hd-toast__text">{item.message}</span>
      {item.action ? (
        <button
          type="button"
          className="hd-toast__btn hd-toast__btn--action"
          onClick={() => {
            toast.dismiss(item.id);
            void item.action?.run();
          }}
        >
          {item.action.label}
        </button>
      ) : null}
      <button
        type="button"
        className="hd-toast__btn"
        aria-label={t("core.feel.dismiss")}
        title={t("core.feel.dismiss")}
        onClick={() => {
          toast.dismiss(item.id);
          item.onClose?.();
        }}
      >
        <svg width="14" height="14" viewBox="0 0 16 16" aria-hidden="true">
          <path d="M4 4l8 8M12 4l-8 8" stroke="currentColor" strokeWidth="2" fill="none" />
        </svg>
      </button>
    </div>
  );
}

/** Mount once, in the root layout. */
export function Toaster() {
  const list = useSyncExternalStore(subscribe, snapshot, () => empty);
  return (
    // No name on the container: a plain box may not carry one (axe aria-prohibited-attr). Each
    // message announces itself (role status or alert).
    <div className="hd-toasts">
      {list.map((item) => (
        <ToastView key={item.id} item={item} />
      ))}
    </div>
  );
}

/**
 * A fixed-height strip for a message inside the page (a form error, a notice). The space stays
 * whether or not there is a message, so showing one never pushes the content below it.
 */
export function AlertSlot({
  children,
  minHeight = 44,
  className,
}: {
  children?: React.ReactNode;
  minHeight?: number;
  className?: string;
}) {
  return (
    <div
      className={`hd-alert-slot${className ? ` ${className}` : ""}`}
      style={{ ["--hd-alert-slot" as string]: `${minHeight}px` }}
      aria-live="polite"
    >
      {children}
    </div>
  );
}
