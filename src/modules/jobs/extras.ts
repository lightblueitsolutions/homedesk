import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import type { FlagChip } from "@/modules/customers/types";
import type { SheetField, SheetHistory } from "./model";

// What the order page shows beside the order's own rows (public.job_extras, DL-5901..5907): the
// customer's flags, staff notes, which files this person may take away, and the whole history.

export interface JobNote {
  id: string;
  body: string;
  at: string;
  /** Null when this person may not see the writer's name (another location). */
  by: string | null;
  can_remove: boolean;
}

interface Entry {
  at: string;
  by: string | null;
  /** The system did it by itself, not a person. */
  is_system: boolean;
}

export type HistoryEntry = Entry &
  (
    | ({ kind: "stage" } & Omit<SheetHistory, "at" | "by">)
    | {
        kind: "change";
        what: string;
        label?: string | null;
        type: SheetField["type"];
        old: string | null;
        new: string | null;
        reason?: string | null;
        /** The words are not kept: changed before they were recorded, or removed with the customer. */
        is_hidden: boolean;
      }
    | {
        kind: "file" | "note";
        what: "added" | "removed" | "restored";
        purpose?: string | null;
        reason?: string | null;
      }
    | { kind: "staff"; what: "added" | "removed"; name: string | null; role: string }
    | { kind: "message"; what: string; name: string | null; channel: string }
    | {
        kind: "bill";
        what: string;
        number?: string | null;
        name?: string | null;
        amount?: string | null;
        old?: string | null;
        new?: string | null;
        reason?: string | null;
      }
  );

export interface JobExtras {
  flags: FlagChip[];
  notes: JobNote[];
  removable_files: string[];
  /** Files whose sending broke off: ten minutes after they were recorded they had not arrived. */
  broken_files?: string[];
  /** Photos that are still being sent (DL-6217). */
  arriving_files?: string[];
  is_customer_paying_delivery: boolean;
  /** A cancellation waits and this person decides it: by role, or in charge of the location (DL-5922). */
  may_decide_cancellation: boolean;
  /** They asked for it themselves, so they can only take it back. */
  is_own_cancel_request: boolean;
  history: HistoryEntry[] | null;
}

/**
 * "Do not pay the driver any extra charge" (Phase 1 section 8.2): for an outside driver, and only
 * while the customer is not already paying a delivery fee.
 */
export const showExtraCharge = (isExternalDriver: boolean, extras: JobExtras | null): boolean =>
  isExternalDriver && !extras?.is_customer_paying_delivery;

type FormatsUsed = Pick<Formats, "day" | "money">;

/** An old or new value as people read it. */
function shown(value: string | null, type: SheetField["type"], what: string, f: FormatsUsed) {
  if (value === null || value === "") return "";
  if (what === "location_kind") return t(`jobs.locationKind.${value}`);
  if (type === "date") return f.day(value);
  if (type === "toggle") return t(value === "true" ? "jobs.history.yes" : "jobs.history.no");
  return value;
}

const LONG = new Set(["custom"]);

/** One line of the order's history in plain words. Stage moves are written by the order page. */
export function historyText(
  e: Exclude<HistoryEntry, { kind: "stage" }>,
  formats: FormatsUsed,
  currency: string,
): string {
  const because = "reason" in e && e.reason ? ` · ${e.reason}` : "";
  switch (e.kind) {
    case "change": {
      const what = LONG.has(e.what) ? (e.label ?? "") : t(`jobs.history.field.${e.what}`);
      if (e.type === "photo")
        return (
          t(
            !e.new
              ? "jobs.history.photoCleared"
              : e.old
                ? "jobs.history.photoChanged"
                : "jobs.history.photoSet",
            { what },
          ) + because
        );
      const from = shown(e.old, e.type, e.what, formats);
      const to = shown(e.new, e.type, e.what, formats);
      if (e.is_hidden || (!from && !to)) return t("jobs.history.changed", { what }) + because;
      if (!from) return t("jobs.history.set", { what, to }) + because;
      if (!to) return t("jobs.history.cleared", { what, from }) + because;
      return t("jobs.history.changedFrom", { what, from, to }) + because;
    }
    case "file":
      return (
        t(`jobs.history.file.${e.what}`, { purpose: t(`jobs.purpose.${e.purpose}`) }) + because
      );
    case "note":
      return t(`jobs.history.note.${e.what}`) + because;
    case "staff":
      return t(`jobs.history.staff.${e.what}`, { name: e.name ?? t("jobs.history.someone") });
    case "message":
      return t(`jobs.history.message.${e.name ? "named" : e.what}`, { name: e.name ?? "" });
    case "bill":
      return (
        t(`jobs.history.bill.${e.what}`, {
          number: e.number ?? "",
          name: e.name ?? "",
          amount: e.amount ? formats.money(Number(e.amount), currency) : "",
          from: e.old ?? "",
          to: e.new ?? "",
        }) + because
      );
  }
}
