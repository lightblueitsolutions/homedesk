"use client";

import { useRef, useState } from "react";
import { Badge, Icon, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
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
  const [d, setD] = useState(day);
  const [staffId, setStaffId] = useState<string | null>(initial?.staff_id ?? null);
  const [busy, setBusy] = useState(false);
  const money = (n: number) => formats.money(n, currency);

  // Only the latest choice may land; the old figures stay, dimmed, until it does (25.6).
  const latest = useRef(0);
  const reload = async (nextDay: string, nextStaff: string | null) => {
    if (!isDay(nextDay)) return;
    const ticket = ++latest.current;
    setBusy(true);
    const next = await load({ day: nextDay, staffId: nextStaff }).catch(() => null);
    if (ticket !== latest.current) return;
    setS(next);
    setBusy(false);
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
            value={d}
            onChange={(e) => {
              setD(e.target.value);
              void reload(e.target.value, staffId);
            }}
          />
        </Field>
        {s?.staff_options?.length ? (
          <Field label={t("money.statement.deskUser")}>
            <Select
              value={staffId ?? ""}
              onChange={(e) => {
                setStaffId(e.target.value);
                void reload(d, e.target.value);
              }}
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
