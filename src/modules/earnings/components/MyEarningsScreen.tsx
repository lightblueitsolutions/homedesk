"use client";

import Link from "next/link";
import { useState } from "react";
import { Button, Icon, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { shiftMonth, type Mine } from "../model";
import { LineRow, TotalsGrid } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

/**
 * My earnings (Phase 1 section 10.1): every staff member's own incentive lines of a month and the
 * totals by status. Phone first: the month switcher and totals sit at the top, lines below.
 */
export function MyEarningsScreen({
  initial,
  month,
  currency,
  load,
  calculatorHref,
}: {
  initial: Mine | null;
  month: string;
  currency: string;
  load: (month: string) => Promise<Mine | null>;
  /** The incentive calculator, when the company has it switched on. */
  calculatorHref?: string;
}) {
  const formats = useFormats();
  const [mine, setMine] = useState(initial);
  const [m, setM] = useState(month);
  const [busy, setBusy] = useState(false);

  const go = async (next: string) => {
    setM(next);
    setBusy(true);
    setMine(await load(next).catch(() => null));
    setBusy(false);
  };

  return (
    <div className="app-stack earn-screen" aria-busy={busy}>
      <PageHeader
        title={t("earnings.mine.title")}
        meta={<span className="earn-muted">{t("earnings.mine.subtitle")}</span>}
      />
      {!mine ? (
        <p className="earn-muted">{t("earnings.mine.notAllowed")}</p>
      ) : (
        <>
          {calculatorHref ? (
            <Link className="earn-calc-link" href={calculatorHref}>
              <Icon name="spark" size={18} />
              {t("incentiveCalculator.openCalculator")}
            </Link>
          ) : null}
          <div className="earn-unpaid">
            <span>{t("earnings.mine.unpaid")}</span>
            <span>{formats.money(mine.unpaid_total, currency)}</span>
          </div>
          <div className="earn-month">
            <Button variant="secondary" onClick={() => void go(shiftMonth(m, -1))}>
              {t("earnings.common.previousMonth")}
            </Button>
            <span className="earn-month__label" aria-live="polite">
              {formats.month(m)}
            </span>
            <Button
              variant="secondary"
              iconRight={<Icon name="chevronRight" size={16} />}
              onClick={() => void go(shiftMonth(m, 1))}
            >
              {t("earnings.common.nextMonth")}
            </Button>
          </div>
          <TotalsGrid totals={mine.totals} currency={currency} />
          {mine.lines.length ? (
            <ul className="earn-list">
              {mine.lines.map((l) => (
                <LineRow key={l.id} line={l} currency={currency} showPerson={false} />
              ))}
            </ul>
          ) : (
            <p className="earn-muted">{t("earnings.mine.empty")}</p>
          )}
        </>
      )}
    </div>
  );
}
