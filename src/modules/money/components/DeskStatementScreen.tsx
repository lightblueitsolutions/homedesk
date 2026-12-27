"use client";

import { useState } from "react";
import { Badge, Icon, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { useChoice } from "@/core/ui/use-choice";
import { Field } from "@/modules/customers/components/Field";
import { isDay, statementTotals, type DeskStatement } from "../model";
import { MoneyLine, MoneySection, WithoutCode } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

/**
 * Desk statement (Phase 1 section 9.1): per desk user per day, the cash received in handovers and
 * what the desk collected itself, by mode. Level 1 sees their own; Level 2 may pick anyone.
 */
export function DeskStatementScreen({
  initial,
  day,
  currency,
  load,
}: {
  initial: DeskStatement | null;
  day: string;
  currency: string;
  load: (input: { day: string; staffId: string | null }) => Promise<DeskStatement | null>;
}) {
  const formats = useFormats();
  const [s, setS] = useState(initial);
  // The day and the person asked for, next to the figures shown: only the newest choice lands, and
  // one that could not be read goes back to what is on the page, never to "not allowed" (DL-6235).
  const { choice, now, read } = useChoice({ day, staffId: initial?.staff_id ?? null });
  const [typed, setTyped] = useState<string | null>(null);
  const [asking, setAsking] = useState(0);
  const busy = asking > 0;
  const money = (n: number) => formats.money(n, currency);

  const reload = async (next: { day: string; staffId: string | null }) => {
    setAsking((n) => n + 1);
    const got = await read(next, () => load(next));
    setAsking((n) => n - 1);
    if (got) setS(got);
  };

  const totals = s ? statementTotals(s) : null;

  return (
    <div
      className="app-stack money-screen hd-live"
      data-refreshing={busy || undefined}
      aria-busy={busy}
    >
      <PageHeader title={t("money.statement.title")} breadcrumbs={[t("money.nav.group")]} />
      <div className="money-filters">
        <Field label={t("money.common.day")}>
          <Input
            type="date"
            value={typed ?? choice.day}
            onChange={(e) => {
              const next = e.target.value;
              // A day that is only half typed is kept in the box and not asked for.
              setTyped(isDay(next) ? null : next);
              if (isDay(next)) void reload({ ...now(), day: next });
            }}
          />
        </Field>
        {s?.staff_options?.length ? (
          <Field label={t("money.statement.deskUser")}>
            <Select
              value={choice.staffId ?? ""}
              onChange={(e) => void reload({ ...now(), staffId: e.target.value })}
              options={s.staff_options.map((o) => ({ value: o.staff_id, label: o.name }))}
            />
          </Field>
        ) : null}
      </div>

      {!s || !totals ? (
        <p className="money-muted">{t("money.statement.notAllowed")}</p>
      ) : (
        <>
          <div className="money-totals">
            <MoneyLine label={t("money.statement.received")} value={money(totals.received)} />
            <MoneyLine label={t("money.statement.deskCash")} value={money(totals.deskCash)} />
            <MoneyLine
              label={t("money.statement.cashTotal")}
              value={money(totals.received + totals.deskCash)}
              strong
            />
            <MoneyLine label={t("money.statement.deskOther")} value={money(totals.deskOther)} />
          </div>

          <MoneySection title={t("money.statement.receivedTitle")}>
            {s.received.length ? (
              <ul className="money-list">
                {s.received.map((r) => (
                  <li key={r.id} className="money-item">
                    <div className="money-item__main">
                      <span className="money-strong">
                        {r.kind === "reverse" ? t("money.statement.reverse") : (r.from_name ?? "")}
                      </span>
                      <span className="money-muted">{formats.dateTime(r.at)}</span>
                      <span
                        className={`money-amount${r.signed_amount < 0 ? " money-amount--minus" : ""}`}
                      >
                        {money(r.signed_amount)}
                      </span>
                    </div>
                    <div className="money-actions">
                      {r.is_driver_unverified ? (
                        <Badge tone="warn" glyph={<Icon name="truck" size={12} />}>
                          {t("money.statement.driverUnverified")}
                        </Badge>
                      ) : null}
                      {r.is_without_code ? (
                        <WithoutCode amount={r.amount} expected={r.expected_amount} money={money} />
                      ) : null}
                      <span className="money-muted">
                        {[r.branch_name, r.reason].filter(Boolean).join(" · ")}
                      </span>
                    </div>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="money-muted">{t("money.statement.noneReceived")}</p>
            )}
          </MoneySection>

          <MoneySection title={t("money.statement.collectedTitle")}>
            {s.collected.length ? (
              <ul className="money-list">
                {s.collected.map((c) => (
                  <li key={c.mode_id} className="money-item">
                    <div className="money-item__main">
                      <span className="money-strong">{c.mode_name}</span>
                      <span className="money-muted">
                        {t("money.statement.lines", { count: c.count })}
                      </span>
                      <span className="money-amount">{money(c.amount)}</span>
                    </div>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="money-muted">{t("money.statement.noneCollected")}</p>
            )}
          </MoneySection>
        </>
      )}
    </div>
  );
}
