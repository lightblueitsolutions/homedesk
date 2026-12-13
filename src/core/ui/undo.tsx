"use client";

import { useCallback, useEffect, useRef, useState, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { Button } from "./index";
import "./undo.css";

/** How long the Undo button stays (standard 6.1 section 9.10: a short window). */
export const UNDO_MS = 8_000;

interface Pending {
  id: number;
  message: string;
  undo: () => Promise<void> | void;
}

/**
 * Routine changes that can be reversed run at once and offer Undo for a few seconds, instead of
 * asking "Are you sure?" first (standard 6.1 section 9.10). Undo makes its own change (the reverse
 * one), so the audit trail keeps both. Confirmation stays only for what cannot be undone and for
 * leaving unsaved changes.
 *
 *   const undo = useUndo();
 *   await save(next); undo.offer(t("…switchedOff", { name }), () => save(!next));
 *   return <>{…}{undo.toast}</>;
 */
export function useUndo(): {
  offer: (message: string, undo: Pending["undo"]) => void;
  toast: ReactNode;
} {
  const [pending, setPending] = useState<Pending | null>(null);
  const [busy, setBusy] = useState(false);
  const seq = useRef(0);

  useEffect(() => {
    if (!pending) return;
    const id = window.setTimeout(
      () => setPending((p) => (p?.id === pending.id ? null : p)),
      UNDO_MS,
    );
    return () => window.clearTimeout(id);
  }, [pending]);

  const offer = useCallback((message: string, undo: Pending["undo"]) => {
    seq.current += 1;
    setPending({ id: seq.current, message, undo });
  }, []);

  const toast = pending ? (
    <div className="hd-undo" role="status">
      <span className="hd-undo__text">{pending.message}</span>
      <Button
        variant="ghost"
        size="sm"
        disabled={busy}
        onClick={async () => {
          const p = pending;
          setBusy(true);
          try {
            await p.undo();
          } finally {
            setBusy(false);
            setPending((cur) => (cur?.id === p.id ? null : cur));
          }
        }}
      >
        {t("core.undo.action")}
      </Button>
    </div>
  ) : null;

  return { offer, toast };
}
