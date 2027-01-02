"use client";

import { useState } from "react";
import { ActionButton, Badge, Button, Dialog, Icon, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields } from "@/core/ui/held-fields";
import { useChoice } from "@/core/ui/use-choice";
import { Field } from "@/modules/customers/components/Field";
import type { MoneyCharts } from "../charts";
import { type CashOverview, type MoneyResult } from "../model";
import { MoneyChartsPanel } from "./MoneyCharts";
import { MoneyTilesRow } from "./MoneyTiles";
import type { PayLaterTile } from "../tiles";
import { AmountField } from "./MoneyFields";
import { MoneyErrors, MoneyLine, MoneySection, newKey, useAction, WithoutCode } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

type Handover = CashOverview["handovers"][number];

/**
 * Cash overview (Level 2, Phase 1 section 9.1): every staff member's cash in hand and overdue,
 * external driver cash not yet handed over (above the company limit marked), handovers waiting for
 * a code, and recent handovers with a reverse entry for mistakes.
 */
export function CashOverviewScreen({
  initial,
  currency,
  charts: initialCharts,
  customerPlural = "Customers",
  customerSingular = "Customer",
  payLater,
  actions,
}: {
  initial: CashOverview;
  currency: string;
  /** The two pictures (UI part C); left out, the screen shows the figures only, as before. */
  charts?: MoneyCharts | null;
  customerPlural?: string;
  customerSingular?: string;
  /** The Pay Later tile's totals (whole company); left out, the tile is not shown. */
  payLater?: PayLaterTile | null;
  actions: {
    load: (branchId: string | null) => Promise<CashOverview | null>;
    charts?: (branchId: string | null) => Promise<MoneyCharts | null>;
    reverse: (input: {
      handoverId: string;
      amount: string;
      reason: string;
      requestKey: string;
    }) => Promise<MoneyResult<unknown>>;
  };
}) {
  const formats = useFormats();
  const [data, setData] = useState(initial);
  const [charts, setCharts] = useState(initialCharts);
  const { choice: branchId, now, read } = useChoice("");
  const [reverse, setReverse] = useState<Handover | null>(null);
  const money = (n: number) => formats.money(n, currency);

  const [loading, setLoading] = useState(0);
  const reload = async (id: string) => {
    setLoading((n) => n + 1);
    const got = await read(id, async () => {
      const [next, pictures] = await Promise.all([
        actions.load(id || null),
        actions.charts ? actions.charts(id || null).catch(() => null) : Promise.resolve(undefined),
      ]);
      return next && { next, pictures };
    });
    setLoading((n) => n - 1);
    if (!got) return;
    setData(got.next);
    if (got.pictures !== undefined) setCharts(got.pictures);
  };

  const staffTotal = data.staff.reduce((a, s) => a + Number(s.cash_in_hand), 0);
  const overdueTotal = data.staff.reduce((a, s) => a + Number(s.overdue), 0);
  const driverTotal = data.drivers.reduce((a, d) => a + Number(d.pending), 0);

  return (
    <div
      className="app-stack money-screen hd-live"
      data-refreshing={loading > 0 || undefined}
      aria-busy={loading > 0}
    >
      <PageHeader title={t("money.overview.title")} breadcrumbs={[t("money.nav.group")]} />
      {data.branches.length > 1 ? (
        <div className="money-filters">
          <Field label={t("money.common.branch")}>
            <Select
              value={branchId}
              onChange={(e) => void reload(e.target.value)}
              options={[
                { value: "", label: t("money.common.allBranches") },
                ...data.branches.map((b) => ({ value: b.id, label: b.name })),
              ]}
            />
          </Field>
        </div>
      ) : null}

      {initialCharts !== undefined || payLater ? (
        <MoneyTilesRow
          tiles={charts?.tiles}
          payLater={payLater}
          currency={currency}
          customerSingular={customerSingular}
          customerPlural={customerPlural}
          allBranches={data.branches.length > 1 && !branchId}
        />
      ) : null}
      {initialCharts !== undefined ? (
        <MoneyChartsPanel
          charts={charts ?? null}
          currency={currency}
          customerPlural={customerPlural}
        />
      ) : null}

      <div className="money-totals">
        <MoneyLine label={t("money.overview.staffCash")} value={money(staffTotal)} strong />
        <MoneyLine
          label={t("money.overview.overdue")}
          value={money(overdueTotal)}
          tone={overdueTotal > 0 ? "danger" : undefined}
        />
        <MoneyLine label={t("money.overview.driverCash")} value={money(driverTotal)} />
      </div>

      <MoneySection title={t("money.overview.staffTitle")}>
        {data.staff.length ? (
          <ul className="money-list">
            {data.staff.map((s) => (
              <li key={s.staff_id} className="money-item">
                <div className="money-item__main">
                  <span className="money-strong">{s.name}</span>
                  <span className="money-muted">{s.branch_name}</span>
                  <span className="money-amount">{money(s.cash_in_hand)}</span>
                </div>
                <div className="money-actions">
                  {s.overdue > 0 ? (
                    <Badge tone="danger" glyph={<Icon name="alert" size={12} />}>
                      {t("money.overview.overdueBadge", { amount: money(s.overdue) })}
                    </Badge>
                  ) : null}
                  {s.oldest_collected_at ? (
                    <span className="money-muted">
                      {t("money.overview.since", {
                        when: formats.dateTime(s.oldest_collected_at),
                      })}
                    </span>
                  ) : null}
                </div>
              </li>
            ))}
          </ul>
        ) : (
          <p className="money-muted">{t("money.overview.noStaff")}</p>
        )}
      </MoneySection>

      <MoneySection title={t("money.overview.driversTitle")}>
        {data.drivers.length ? (
          <ul className="money-list">
            {data.drivers.map((d) => (
              <li key={d.driver_id} className="money-item">
                <div className="money-item__main">
                  <span className="money-strong">{d.name}</span>
                  {d.is_over_limit ? (
                    <Badge tone="danger" glyph={<Icon name="alert" size={12} />}>
                      {t("money.overview.overLimit")}
                    </Badge>
                  ) : null}
                  <span className="money-amount">{money(d.pending)}</span>
                </div>
              </li>
            ))}
          </ul>
        ) : (
          <p className="money-muted">{t("money.overview.noDrivers")}</p>
        )}
      </MoneySection>

      {data.waiting.length ? (
        <MoneySection title={t("money.overview.waitingTitle")}>
          <ul className="money-list">
            {data.waiting.map((w) => (
              <li key={w.attempt_id} className="money-item">
                <div className="money-item__main">
                  <span>
                    {t("money.overview.waitingLine", { from: w.from_name, to: w.to_name })}
                  </span>
                  <span className="money-amount">{money(w.counted_amount)}</span>
                </div>
              </li>
            ))}
          </ul>
        </MoneySection>
      ) : null}

      <MoneySection title={t("money.overview.handoversTitle")}>
        {data.handovers.length ? (
          <ul className="money-list">
            {data.handovers.map((h) => (
              <li key={h.id} className="money-item">
                <div className="money-item__main">
                  <span className="money-strong">
                    {h.kind === "reverse"
                      ? t("money.overview.reverseLine", { name: h.from_name ?? "" })
                      : t("money.overview.handoverLine", {
                          from: h.from_name ?? "",
                          to: h.to_name,
                        })}
                  </span>
                  <span className="money-muted">{formats.dateTime(h.at)}</span>
                  <span
                    className={`money-amount${h.kind === "reverse" ? " money-amount--minus" : ""}`}
                  >
                    {money(h.kind === "reverse" ? -h.amount : h.amount)}
                  </span>
                </div>
                <div className="money-actions">
                  {h.kind === "external_driver" ? (
                    <Badge tone="warn" glyph={<Icon name="truck" size={12} />}>
                      {t("money.statement.driverUnverified")}
                    </Badge>
                  ) : null}
                  {h.is_without_code ? (
                    <WithoutCode amount={h.amount} expected={h.expected_amount} money={money} />
                  ) : null}
                  {h.reversed > 0 ? (
                    <span className="money-muted">
                      {t("money.overview.reversed", { amount: money(h.reversed) })}
                    </span>
                  ) : null}
                  {h.reason ? <span className="money-muted">{h.reason}</span> : null}
                  {h.kind !== "reverse" && h.reversed < h.amount ? (
                    <Button size="sm" variant="ghost" onClick={() => setReverse(h)}>
                      {t("money.overview.reverse")}
                    </Button>
                  ) : null}
                </div>
              </li>
            ))}
          </ul>
        ) : (
          <p className="money-muted">{t("money.overview.noHandovers")}</p>
        )}
      </MoneySection>

      {reverse ? (
        <ReverseDialog
          handover={reverse}
          money={money}
          onClose={() => setReverse(null)}
          reRead={() => void reload(now())}
          onDone={() => {
            setReverse(null);
            void reload(now());
          }}
          action={actions.reverse}
        />
      ) : null}
    </div>
  );
}

function ReverseDialog({
  handover,
  money,
  onClose,
  reRead,
  onDone,
  action,
}: {
  handover: Handover;
  money: (n: number) => string;
  onClose: () => void;
  /** Closed without an answer: the figures behind are read again. */
  reRead: () => void;
  onDone: () => void;
  action: (input: {
    handoverId: string;
    amount: string;
    reason: string;
    requestKey: string;
  }) => Promise<MoneyResult<unknown>>;
}) {
  const [key] = useState(newKey);
  const [amount, setAmount] = useState(String(handover.amount - handover.reversed));
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction(true, reRead);
  return (
    <Dialog
      open
      title={t("money.overview.reverse")}
      description={t("money.overview.reverseHelp", {
        amount: money(handover.amount),
        from: handover.from_name ?? "",
      })}
      onClose={onClose}
      footer={
        <div className="money-actions money-actions--end">
          <Button variant="ghost" onClick={onClose} disabled={busy}>
            {t("money.common.back")}
          </Button>
          <ActionButton
            type="submit"
            form="money-reverse-form"
            variant="primary"
            busy={busy}
            doneLabel={false}
          >
            {t("money.overview.reverseSave")}
          </ActionButton>
        </div>
      }
    >
      <form
        id="money-reverse-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() => action({ handoverId: handover.id, amount, reason, requestKey: key })).then(
            (r) => r !== null && onDone(),
          );
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          <AmountField value={amount} onChange={setAmount} />
          <Field label={t("money.common.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        </HeldFields>
      </form>
    </Dialog>
  );
}
