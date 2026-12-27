"use client";

import Link from "next/link";
import { useState } from "react";
import { Button, Icon, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { useChoice } from "@/core/ui/use-choice";
import { shiftMonth, type Line, type Mine } from "../model";
import { DisputeDialog, type DisputeAction } from "./LineDialogs";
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
  dispute,
}: {
  initial: Mine | null;
  month: string;
  currency: string;
  load: (month: string) => Promise<Mine | null>;
  /** The incentive calculator, when the company has it switched on. */
  calculatorHref?: string;
  dispute: DisputeAction;
}) {
  const formats = useFormats();
  const [mine, setMine] = useState(initial);
  const { choice: m, now, read } = useChoice(month);
  const [busy, setBusy] = useState(false);
  const [about, setAbout] = useState<Line | null>(null);
  const [sent, setSent] = useState(false);

  const go = async (next: string) => {
    setSent(false);
    setBusy(true);
    // Without an answer the month that was shown stays, with its own name.
    const got = await read(next, () => load(next));
    if (got) setMine(got);
    setBusy(false);
  };

  const row = (l: Line) => (
    <LineRow
      key={l.id}
      line={l}
      currency={currency}
      showPerson={false}
      actions={
        l.can_dispute ? (
          <Button variant="secondary" onClick={() => setAbout(l)}>
            {t("earnings.mine.dispute")}
          </Button>
        ) : undefined
      }
    />
  );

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
          {sent ? (
            <p className="earn-ok" role="status">
              {t("earnings.mine.disputeSent")}
            </p>
          ) : null}
          {mine.to_take_back?.length ? (
            <section className="earn-panel" aria-label={t("earnings.mine.takeBackTitle")}>
              <h2 className="earn-section__title">{t("earnings.mine.takeBackTitle")}</h2>
              <p className="earn-muted">{t("earnings.mine.takeBackHint")}</p>
              <ul className="earn-list">{mine.to_take_back.map(row)}</ul>
            </section>
          ) : null}
          <div className="earn-month">
            <Button variant="secondary" onClick={() => void go(shiftMonth(now(), -1))}>
              {t("earnings.common.previousMonth")}
            </Button>
            <span className="earn-month__label" aria-live="polite">
              {formats.month(m)}
            </span>
            <Button
              variant="secondary"
              iconRight={<Icon name="chevronRight" size={16} />}
              onClick={() => void go(shiftMonth(now(), 1))}
            >
              {t("earnings.common.nextMonth")}
            </Button>
          </div>
          <TotalsGrid totals={mine.totals} currency={currency} />
          {mine.lines.length ? (
            <ul className="earn-list">{mine.lines.map(row)}</ul>
          ) : (
            <p className="earn-muted">{t("earnings.mine.empty")}</p>
          )}
        </>
      )}
      {about ? (
        <DisputeDialog
          line={about}
          currency={currency}
          dispute={dispute}
          onClose={() => setAbout(null)}
          onDone={async () => {
            setAbout(null);
            await go(now());
            setSent(true);
          }}
        />
      ) : null}
    </div>
  );
}
