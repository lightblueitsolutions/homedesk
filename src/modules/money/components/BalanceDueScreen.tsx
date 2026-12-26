"use client";

import Link from "next/link";
import { useRef, useState } from "react";
import { ActionButton, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { useFormats } from "@/core/regional/RegionalProvider";
import { type BalanceDue, type BillToCheck, type MoneyResult } from "../model";
import { MoneyErrors, MoneyLine, MoneySection, useAction } from "./shared";

/**
 * Balance due (DL-5706): finished orders still not paid in full, with the reason, and money the
 * company owes back. Each opens its order, where the later payment or the refund is recorded.
 * "Bills to check" (DL-5734) shows only when a bill photo read as another amount.
 */
export function BalanceDueScreen({
  initial,
  initialToCheck,
  currency,
  actions,
}: {
  initial: BalanceDue;
  initialToCheck: BillToCheck[];
  currency: string;
  actions: {
    load: (branchId: string) => Promise<{ list: BalanceDue; toCheck: BillToCheck[] } | null>;
    seen: (attachmentId: string) => Promise<MoneyResult<unknown>>;
  };
}) {
  const [data, setData] = useState(initial);
  const [toCheck, setToCheck] = useState(initialToCheck);
  const [branchId, setBranchId] = useState(initial.branch_id);
  const [loading, setLoading] = useState(false);
  const [failed, setFailed] = useState(false);
  // Only the latest choice may land, so a slow earlier answer never shows.
  const latest = useRef(0);
  const page = useRef<HTMLDivElement>(null);
  const { busy, errors, run } = useAction(false);
  const formats = useFormats();
  const money = (n: number) => formats.money(n, currency);

  const choose = async (id: string) => {
    const ticket = ++latest.current;
    setBranchId(id);
    setLoading(true);
    setFailed(false);
    const next = await actions.load(id).catch(() => null);
    if (ticket !== latest.current) return;
    setLoading(false);
    if (!next) {
      // The lists still show the location before, so the choice goes back to it.
      setBranchId(data.branch_id);
      return setFailed(true);
    }
    setData(next.list);
    setToCheck(next.toCheck);
  };

  const total = data.due.reduce((sum, d) => sum + Number(d.balance), 0);
  const back = data.give_back.reduce((sum, d) => sum + Number(d.amount), 0);
  const order = (job: { job_id: string; job_number: string }) => (
    <Link className="money-mono money-tap" href={`/jobs/${job.job_id}`}>
      {job.job_number}
    </Link>
  );

  return (
    <div
      ref={page}
      tabIndex={-1}
      className="app-stack money-screen hd-live"
      data-refreshing={loading || undefined}
      aria-busy={loading}
    >
      <PageHeader title={t("money.due.title")} breadcrumbs={[t("money.nav.group")]} />
      {data.branches.length > 1 ? (
        <div className="money-filters">
          <Field label={t("money.common.branch")}>
            <Select
              value={branchId}
              onChange={(e) => void choose(e.target.value)}
              options={data.branches.map((b) => ({ value: b.id, label: b.name }))}
            />
          </Field>
        </div>
      ) : null}
      {failed ? <MoneyErrors errors={["failed"]} /> : null}

      <div className="money-totals">
        <MoneyLine label={t("money.due.total")} value={money(total)} strong />
        {back > 0 ? <MoneyLine label={t("money.due.backTotal")} value={money(back)} /> : null}
      </div>

      <MoneySection title={t("money.due.dueTitle")}>
        {data.due.length ? (
          <ul className="money-list">
            {data.due.map((d) => (
              <li key={d.job_id} className="money-item">
                <div className="money-item__main">
                  {order(d)}
                  <span className="money-strong">{d.customer_name}</span>
                  <span className="money-amount">{money(d.balance)}</span>
                </div>
                <p className="money-muted">
                  {[
                    d.reason
                      ? t("money.due.reason", { reason: d.reason })
                      : t("money.due.noReason"),
                    d.by,
                    formats.dateTime(d.since),
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </p>
              </li>
            ))}
          </ul>
        ) : (
          <p className="money-muted">{t("money.due.none")}</p>
        )}
      </MoneySection>

      {data.give_back.length ? (
        <MoneySection title={t("money.due.backTitle")}>
          <p className="money-muted">{t("money.due.backHint")}</p>
          <ul className="money-list">
            {data.give_back.map((d) => (
              <li key={d.job_id} className="money-item">
                <div className="money-item__main">
                  {order(d)}
                  <span className="money-strong">{d.customer_name}</span>
                  {Number(d.amount) > 0 ? (
                    <span className="money-amount">{money(d.amount)}</span>
                  ) : null}
                </div>
                {Number(d.other) > 0 ? (
                  <p>{t("money.panel.notMoney", { amount: money(d.other) })}</p>
                ) : null}
                <p className="money-muted">{formats.dateTime(d.since)}</p>
              </li>
            ))}
          </ul>
        </MoneySection>
      ) : null}

      {toCheck.length ? (
        <MoneySection title={t("money.due.checkTitle")}>
          <p className="money-muted">{t("money.due.checkHint")}</p>
          <MoneyErrors errors={errors} />
          <ul className="money-list">
            {toCheck.map((c) => (
              <li key={c.attachment_id} className="money-item">
                <div className="money-item__main">
                  {order(c)}
                  <span>
                    {t("money.due.checkLine", {
                      read: money(c.read_amount),
                      bill: money(c.bill_amount),
                    })}
                  </span>
                </div>
                <div className="money-actions">
                  <ActionButton
                    size="sm"
                    variant="secondary"
                    busy={busy}
                    doneLabel={false}
                    onAction={() =>
                      run(() => actions.seen(c.attachment_id)).then((r) => {
                        if (r === null) return;
                        setToCheck((l) => l.filter((x) => x.attachment_id !== c.attachment_id));
                        // Its button is gone: the keyboard stays on this page, not at the top.
                        page.current?.focus({ preventScroll: true });
                      })
                    }
                  >
                    {t("money.due.seen")}
                  </ActionButton>
                </div>
              </li>
            ))}
          </ul>
        </MoneySection>
      ) : null}
    </div>
  );
}
