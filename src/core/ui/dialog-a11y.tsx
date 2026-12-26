"use client";

import { useEffect, useId, useRef, type ComponentType } from "react";
import type { DialogProps } from "./ds/types";

/** Open dialogs, newest last: Escape and Tab belong to the newest one only. */
const openStack: symbol[] = [];

const FOCUSABLE = [
  "a[href]",
  "button:not([disabled])",
  "input:not([disabled]):not([type='hidden'])",
  "select:not([disabled])",
  "textarea:not([disabled])",
  "[tabindex]:not([tabindex='-1'])",
  "[contenteditable='true']",
].join(",");

function focusables(root: HTMLElement): HTMLElement[] {
  return Array.from(root.querySelectorAll<HTMLElement>(FOCUSABLE)).filter((el) => {
    if (el.closest("[hidden], [inert]")) return false;
    const style = window.getComputedStyle(el);
    return style.display !== "none" && style.visibility !== "hidden";
  });
}

/**
 * Adds what standard 6.1 section 9.11 asks of every dialog to the design-system dialog, without
 * changing its look: Escape closes it (when it can be closed), Tab and Shift+Tab stay inside it,
 * and focus moves into it when it opens and goes back to the button that opened it when it closes.
 * The dialog is named by its title. With dialogs on top of dialogs, only the newest one
 * answers the keys.
 */
export function withDialogA11y(Base: ComponentType<DialogProps>): ComponentType<DialogProps> {
  function Dialog(props: DialogProps) {
    const host = useRef<HTMLSpanElement>(null);
    const titleId = useId();
    const onClose = useRef(props.onClose);
    useEffect(() => {
      onClose.current = props.onClose;
    });
    const open = props.open !== false;

    useEffect(() => {
      if (!open) return;
      const me = Symbol("dialog");
      openStack.push(me);
      const opener = document.activeElement as HTMLElement | null;
      const box = () => host.current?.querySelector<HTMLElement>("[role='dialog']") ?? null;
      const top = () => openStack[openStack.length - 1] === me;

      const dialog = box();
      if (dialog) {
        if (!dialog.hasAttribute("tabindex")) dialog.setAttribute("tabindex", "-1");
        // A screen reader says the title when the dialog opens.
        const title = dialog.querySelector("h2");
        if (title && !dialog.hasAttribute("aria-label")) {
          title.id ||= titleId;
          dialog.setAttribute("aria-labelledby", title.id);
        }
        // A box inside the dialog that already asked for focus (autoFocus) keeps it.
        if (!dialog.contains(document.activeElement)) {
          const body = dialog.querySelector<HTMLElement>(".hd-dialog__body");
          const first = (body && focusables(body)[0]) ?? focusables(dialog)[0] ?? dialog;
          first.focus({ preventScroll: true });
        }
      }

      const onKey = (e: KeyboardEvent) => {
        if (!top()) return;
        const d = box();
        if (!d) return;
        if (e.key === "Escape") {
          if (onClose.current) {
            e.preventDefault();
            e.stopPropagation();
            onClose.current();
          }
          return;
        }
        if (e.key !== "Tab") return;
        const list = focusables(d);
        if (list.length === 0) {
          e.preventDefault();
          d.focus();
          return;
        }
        const first = list[0]!;
        const last = list[list.length - 1]!;
        const active = document.activeElement;
        if (e.shiftKey && (active === first || !d.contains(active))) {
          e.preventDefault();
          last.focus();
        } else if (!e.shiftKey && (active === last || !d.contains(active))) {
          e.preventDefault();
          first.focus();
        }
      };
      document.addEventListener("keydown", onKey, true);
      return () => {
        document.removeEventListener("keydown", onKey, true);
        const at = openStack.indexOf(me);
        if (at > -1) openStack.splice(at, 1);
        // Back to where the person was, if that button is still on the screen.
        if (opener && opener.isConnected && typeof opener.focus === "function") {
          opener.focus({ preventScroll: true });
        }
      };
    }, [open, titleId]);

    return (
      <span ref={host} className="hd-dialog-host">
        <Base {...props} />
      </span>
    );
  }
  Dialog.displayName = "Dialog";
  return Dialog;
}
