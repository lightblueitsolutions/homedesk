"use client";

import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import type { Mine } from "../model";
import { PayoutRow } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

/**
 * A staff driver's own pay, on the phone (DL-774): what the company owes them now, and their lines
 * (unsettled ones, and settled ones of the last 60 days). Read only: the desk approves and settles.
 */
export function MyDriverPayScreen({ mine, currency }: { mine: Mine | null; currency: string }) {
  const formats = useFormats();
  return (
    <div className="app-stack earn-screen">
      <PageHeader
        title={t("driverPay.mine.title")}
        meta={
          mine?.profile_name ? (
            <span className="earn-muted">
              {t("driverPay.mine.profile", { name: mine.profile_name })}
            </span>
          ) : undefined
        }
      />
      {!mine ? (
        <p className="earn-muted">{t("driverPay.mine.notAllowed")}</p>
      ) : (
        <>
          <div className="dp-owed">
            <span>{t("driverPay.mine.owed")}</span>
            <span className="dp-owed__amount">{formats.money(mine.owed_amount, currency)}</span>
            <span className="earn-muted">
              {t("driverPay.mine.approved", {
                amount: formats.money(mine.approved_amount, currency),
              })}
            </span>
          </div>
          {mine.lines.length ? (
            <ul className="earn-list">
              {mine.lines.map((l) => (
                <PayoutRow key={l.id} line={l} currency={currency} showDriver={false} />
              ))}
            </ul>
          ) : (
            <p className="earn-muted">{t("driverPay.mine.empty")}</p>
          )}
        </>
      )}
    </div>
  );
}
