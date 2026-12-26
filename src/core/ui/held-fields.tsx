"use client";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { mayHaveArrived } from "@/core/idempotency/keyed";
import { refreshWhenReached } from "./refresh-when-reached";
import "./held-fields.css";

/**
 * For a form that keeps ONE one-time key, as every money form does: when no answer came, the save may
 * have arrived, so its values may not change any more. A changed amount would be answered with the
 * first one, or be recorded beside it. The same press again brings the answer; to change something the
 * person closes the form, and the page behind is read again, so it shows what was really recorded
 * (DL-6225). Only "saved" frees it: a refusal of the second press says nothing sure about the first.
 * `reRead` is for a page that keeps its own copy of what it shows; `free` is for a form that stays on
 * the page and cannot be closed: call it once the page was read again.
 */
export function useHeld(
  reRead?: () => void,
): [held: boolean, heard: (answer: { ok: boolean }) => void, free: () => void] {
  const router = useRouter();
  const [held, setHeld] = useState(false);
  const now = useRef({ held: false, isGone: false, refresh: reRead ?? router.refresh });
  useEffect(() => {
    now.current.refresh = reRead ?? router.refresh;
  }, [router, reRead]);
  useEffect(() => {
    const it = now.current;
    it.isGone = false;
    return () => {
      it.isGone = true;
      if (it.held) refreshWhenReached(it.refresh);
    };
  }, []);
  const heard = useCallback((answer: { ok: boolean }) => {
    const it = now.current;
    it.held = !answer.ok && (it.held || mayHaveArrived(answer));
    // Closed while the save was still on its way: the page does not know of it yet.
    if (it.isGone && it.held) refreshWhenReached(it.refresh);
    setHeld(it.held);
  }, []);
  const free = useCallback(() => {
    now.current.held = false;
    setHeld(false);
  }, []);
  return [held, heard, free];
}

/** The fields of such a form, and why they cannot be changed for now. */
export function HeldFields({ held, children }: { held: boolean; children: ReactNode }) {
  return (
    <fieldset className="held-fields" disabled={held}>
      {held ? <p className="held-fields__note">{t("core.held")}</p> : null}
      {children}
    </fieldset>
  );
}
