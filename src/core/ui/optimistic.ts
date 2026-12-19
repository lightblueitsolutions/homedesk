"use client";

import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { newRequestKey } from "@/core/idempotency/key";
import { toast } from "./toast";

/**
 * Change the screen first, confirm with the server after (standard 8.1 section 25.5).
 *
 * ONLY for low-risk actions that almost always work. Every use names what kind of action it is.
 * The never-list in section 25.5 (money, billing, staff pay, financial figures, sensitive records,
 * permissions or roles, deletes that cannot be undone) is refused: those wait for the server and
 * use ActionButton instead. Refused kinds are not allowed by the type, and are refused again when
 * the screen runs, so a forced cast cannot slip through.
 *
 * How it works: the hook keeps the last confirmed data (`base`) and the list of changes still on
 * their way. What the screen shows is the confirmed data with those changes laid on top. When the
 * server says yes, the change joins the confirmed data (with the server's real ids and counts, via
 * `reconcile`). When it says no, only that change is taken off (an exact roll back, other changes
 * stay), and an error message offers Try again with the same one-time key (standard 1.3), so a
 * retry can never save twice.
 *
 * Write `apply` and `reconcile` so that running them on data that already has the change does no
 * harm (replace by id, set a value), because a refresh from the server can arrive first.
 *
 *   const notes = useOptimisticMutation({
 *     kind: "note",
 *     source: serverNotes,                      // new data from the server replaces the base
 *     apply: (list, text) => [...list, { id: `tmp-${Date.now()}`, text }],
 *     run: (text, key) => addNote(jobId, text, key),
 *     reconcile: (list, saved) => [...list.filter((n) => n.id !== saved.id), saved],
 *     errorMessage: () => message("notes.failed"),
 *   });
 *   notes.data   // what to draw
 *   notes.mutate("Called back, will visit at 4")
 */

/** Kinds of action that may change the screen first. */
export const LOW_RISK_KINDS = [
  "status", // mark done, move to the next stage, open/close
  "toggle", // switch a setting or a flag on or off (not a permission)
  "pin", // pin, star, favourite, mark as read
  "note", // add a note or comment
  "reorder", // drag to a new place in a list
  "smallEdit", // rename, short text fix
] as const;
export type LowRiskKind = (typeof LOW_RISK_KINDS)[number];

/** Section 25.5 never-list: these always wait for the server. */
export const NEVER_OPTIMISTIC = [
  "money",
  "billing",
  "payroll",
  "financialFigure",
  "sensitiveRecord",
  "permission",
  "role",
  "permanentDelete",
] as const;
export type NeverOptimisticKind = (typeof NEVER_OPTIMISTIC)[number];

export class OptimisticRefused extends Error {
  constructor(kind: string) {
    super(
      `useOptimisticMutation refused "${kind}": standard 8.1 section 25.5 says this kind of action waits for the server. Use ActionButton instead.`,
    );
    this.name = "OptimisticRefused";
  }
}

/** Throws OptimisticRefused unless `kind` is on the low-risk list. */
export function assertLowRisk(kind: string): asserts kind is LowRiskKind {
  if (!(LOW_RISK_KINDS as readonly string[]).includes(kind)) throw new OptimisticRefused(kind);
}

export interface OptimisticOptions<S, V, R> {
  kind: LowRiskKind;
  /**
   * The data as the server last sent it (a prop or state, never a new literal on each draw).
   * When this changes, it becomes the new base.
   */
  source: S;
  /** The change as the screen should show it at once. Must not change `data` in place. */
  apply: (data: S, vars: V) => S;
  /** Saves on the server. Gets the one-time key of this action (the same on Try again). */
  run: (vars: V, requestKey: string) => Promise<R>;
  /** Puts the server's answer (real ids, counts) into the data. Default: keep `apply`'s result. */
  reconcile?: (data: S, result: R, vars: V) => S;
  /** The short message for a failure, from the module's code map (standard 1.9). */
  errorMessage?: (error: unknown, vars: V) => string;
  /** Turn off the Try again button for this action. */
  noRetry?: boolean;
  onSettled?: (ok: boolean, vars: V) => void;
}

interface PendingChange<V> {
  id: number;
  vars: V;
  key: string;
}

/** What one send needs from the hook. Kept outside React so a Try again can send again. */
interface Ctx<S, V, R> {
  opts: { current: OptimisticOptions<S, V, R> };
  mounted: { current: boolean };
  seq: { current: number };
  setBase: (f: (b: S) => S) => void;
  setChanges: (f: (l: PendingChange<V>[]) => PendingChange<V>[]) => void;
}

async function send<S, V, R>(ctx: Ctx<S, V, R>, change: PendingChange<V>): Promise<boolean> {
  const o = ctx.opts.current;
  try {
    const result = await o.run(change.vars, change.key);
    if (!ctx.mounted.current) return true;
    // Confirmed: fold this change into the base and take it off the pending list together.
    ctx.setBase((b) =>
      o.reconcile ? o.reconcile(b, result, change.vars) : o.apply(b, change.vars),
    );
    ctx.setChanges((list) => list.filter((c) => c.id !== change.id));
    o.onSettled?.(true, change.vars);
    return true;
  } catch (error) {
    if (!ctx.mounted.current) return false;
    // Roll back exactly this change; other changes stay.
    ctx.setChanges((list) => list.filter((c) => c.id !== change.id));
    const message = o.errorMessage?.(error, change.vars) ?? t("core.errors.generic");
    toast.error(
      message,
      o.noRetry
        ? undefined
        : {
            action: {
              label: t("core.feel.retry"),
              run: () => {
                // Same one-time key: if the first try did reach the server, nothing saves twice.
                const again = { ...change, id: ++ctx.seq.current };
                ctx.setChanges((list) => [...list, again]);
                void send(ctx, again);
              },
            },
          },
    );
    o.onSettled?.(false, change.vars);
    return false;
  }
}

export interface OptimisticResult<S, V> {
  /** What to draw: confirmed data plus the changes still on their way. */
  data: S;
  /** Start a change. Resolves true when the server confirmed it, false when it was rolled back. */
  mutate: (vars: V) => Promise<boolean>;
  /** How many changes are still on their way. */
  pending: number;
}

export function useOptimisticMutation<S, V, R = unknown>(
  options: OptimisticOptions<S, V, R>,
): OptimisticResult<S, V> {
  assertLowRisk(options.kind);

  const [base, setBase] = useState<S>(options.source);
  const [changes, setChanges] = useState<PendingChange<V>[]>([]);

  // New data from the server (a refresh, a live update) is the new confirmed base. Changes still
  // on their way stay on top of it. (Adjusting state while drawing, as React recommends.)
  const [lastSource, setLastSource] = useState<S>(options.source);
  if (lastSource !== options.source) {
    setLastSource(options.source);
    setBase(options.source);
  }

  const opts = useRef(options);
  const mounted = useRef(true);
  const seq = useRef(0);
  useLayoutEffect(() => {
    opts.current = options;
  });
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  const mutate = useCallback((vars: V) => {
    assertLowRisk(opts.current.kind);
    const change = { id: ++seq.current, vars, key: newRequestKey() };
    setChanges((list) => [...list, change]);
    return send({ opts, mounted, seq, setBase, setChanges }, change);
  }, []);

  const { apply } = options;
  const data = changes.reduce((d, c) => apply(d, c.vars), base);

  return { data, mutate, pending: changes.length };
}
