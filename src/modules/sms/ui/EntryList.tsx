"use client";

import type { ReactNode } from "react";
import { t } from "@/core/i18n";
import type { CreditEntry } from "../model";
import { useFormats } from "@/core/regional/RegionalProvider";

/** The credit ledger, newest first. `action` adds a control under an entry (the super admin's "Correct"). */
export function EntryList({
  entries,
  action,
}: {
  entries: CreditEntry[];
  action?: (e: CreditEntry) => ReactNode;
}) {
  const formats = useFormats();
  if (!entries.length) return <p className="sms-muted">{t("sms.ledger.empty")}</p>;
  return (
    <ul className="sms-list" aria-label={t("sms.ledger.title")}>
      {entries.map((e) => {
        return (
          <li key={e.id} className="sms-row">
            <div className="sms-row__main">
              <span className="sms-row__title">{t(`sms.ledger.kinds.${e.kind}`)}</span>
              <span className="sms-muted">
                {formats.dateTime(e.createdAt)}
              </span>
              {e.note ? <span className="sms-muted">{e.note}</span> : null}
            </div>
            <span
              className={`sms-row__amount${e.signedCredits < 0 ? " sms-row__amount--minus" : ""}`}
            >
              {`${e.signedCredits > 0 ? "+" : "−"}${formats.count(Math.abs(e.signedCredits))}`}
            </span>
            {action ? <div className="sms-row__wide">{action(e)}</div> : null}
          </li>
        );
      })}
    </ul>
  );
}
