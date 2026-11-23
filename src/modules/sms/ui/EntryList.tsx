"use client";

import type { ReactNode } from "react";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import type { CreditEntry } from "../model";

const fmt = new Intl.NumberFormat("en-IN");

/** A signed number of credits: +1,000 or −1. */
export const signedCredits = (n: number) => `${n > 0 ? "+" : "−"}${fmt.format(Math.abs(n))}`;
export const credits = (n: number) => fmt.format(n);

/** The credit ledger, newest first. `action` adds a control under an entry (the super admin's "Correct"). */
export function EntryList({
  entries,
  timeZone,
  action,
}: {
  entries: CreditEntry[];
  timeZone: string;
  action?: (e: CreditEntry) => ReactNode;
}) {
  if (!entries.length) return <p className="sms-muted">{t("sms.ledger.empty")}</p>;
  return (
    <ul className="sms-list" aria-label={t("sms.ledger.title")}>
      {entries.map((e) => {
        const at = new Date(e.createdAt);
        return (
          <li key={e.id} className="sms-row">
            <div className="sms-row__main">
              <span className="sms-row__title">{t(`sms.ledger.kinds.${e.kind}`)}</span>
              <span className="sms-muted">
                {`${formatShortDate(at, timeZone)}, ${formatClockTime(at, timeZone)}`}
              </span>
              {e.note ? <span className="sms-muted">{e.note}</span> : null}
            </div>
            <span
              className={`sms-row__amount${e.signedCredits < 0 ? " sms-row__amount--minus" : ""}`}
            >
              {signedCredits(e.signedCredits)}
            </span>
            {action ? <div className="sms-row__wide">{action(e)}</div> : null}
          </li>
        );
      })}
    </ul>
  );
}
