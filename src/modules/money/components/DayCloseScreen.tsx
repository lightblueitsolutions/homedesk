"use client";

import Link from "next/link";
import { useRef, useState, type ReactNode } from "react";
import { ActionButton, Badge, Button, Icon, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import {
  difference,
  parseAmount,
  type DayClosePreview,
  type MoneyBranch,
  type MoneyResult,
} from "../model";
import { MoneyErrors, MoneyLine, MoneySection, newKey, useAction } from "./shared";

type JobRef = { id: string; job_number: string; person_name?: string | null };
type Holder = { name: string; amount: number };
type Correction = {
  type: string;
  kind: string;
  amount: number;
  job_number: string | null;
  at: string;
};

const list = <T,>(v: unknown): T[] => (Array.isArray(v) ? (v as T[]) : []);

/**
 * Day-end close (Phase 1 section 9.6): one per branch per day. The checklist shows what is still
 * open (orders out with staff, numbers pending, cash not handed over, corrections made today); the
 * counted desk cash is compared with what is expected, and a difference needs a reason. A closed
 * day never changes; money recorded after it goes to the next day.
 */
export function DayCloseScreen({
  branches,
  initialBranchId,
  initial,
  currency,
  actions,
}: {
  branches: MoneyBranch[];
  initialBranchId: string;
  initial: DayClosePreview | null;
  currency: string;
  actions: {
    load: (input: { branchId: string; day: string | null }) => Promise<DayClosePreview | null>;
    close: (input: {
      branchId: string;
      day: string;
      countedAmount: string;
      differenceReason: string | null;
      requestKey: string;
    }) => Promise<MoneyResult<unknown>>;
  };
}) {
  const [branchId, setBranchId] = useState(initialBranchId);
  const [p, setP] = useState(initial);
  const [counted, setCounted] = useState("");
  const [reason, setReason] = useState("");
  const [key, setKey] = useState(newKey);
  const { busy, errors, run } = useAction(false);
  const formats = useFormats();
  const money = (n: number) => formats.money(n, currency);
  const closable = branches.filter((b) => b.can_close);

  // Only the latest choice may land; the old day stays, dimmed, until it does (25.6).
  const latest = useRef(0);
  const [loading, setLoading] = useState(false);
  const reload = async (id: string, day: string | null) => {
    const ticket = ++latest.current;
    setLoading(true);
    const next = await actions.load({ branchId: id, day }).catch(() => null);
    if (ticket !== latest.current) return;
    setLoading(false);
    setP(next);
    setCounted("");
    setReason("");
    setKey(newKey());
  };

  const day = formats.day;
  const c = p?.checklist ?? {};
  const expected = Number((c as { expected_desk_cash?: number }).expected_desk_cash ?? 0);
  const countedOk = /^0+(\.0{1,2})?$/.test(counted.trim()) || parseAmount(counted) !== null;
  const diff = countedOk ? difference(Number(counted.replace(/,/g, "")), expected) : 0;
  // A day closed before DL-5411 kept only the orders already started.
  const out = list<JobRef>(c.out_with_staff ?? c.in_progress);
  const pending = list<JobRef>(c.number_pending);
  const fieldCash = list<Holder>(c.field_cash);
  const driverCash = list<Holder>(c.driver_cash);
  const corrections = list<Correction>(c.corrections);

  return (
    <div
      className="app-stack money-screen hd-live"
      data-refreshing={loading || undefined}
      aria-busy={loading}
    >
      <PageHeader title={t("money.close.title")} breadcrumbs={[t("money.nav.group")]} />
      <div className="money-filters">
        {closable.length > 1 ? (
          <Field label={t("money.common.branch")}>
            <Select
              value={branchId}
              onChange={(e) => {
                setBranchId(e.target.value);
                void reload(e.target.value, null);
              }}
              options={closable.map((b) => ({ value: b.id, label: b.name }))}
            />
          </Field>
        ) : null}
        {p ? (
          <Field label={t("money.common.day")} hint={t("money.close.dayHint")}>
            <Input
              type="date"
              value={p.day}
              max={p.open_day}
              onChange={(e) => {
                if (/^\d{4}-\d{2}-\d{2}$/.test(e.target.value))
                  void reload(branchId, e.target.value);
              }}
            />
          </Field>
        ) : null}
      </div>

      {!p ? (
        <p className="money-muted">{t("money.close.notAllowed")}</p>
      ) : (
        <>
          <p className="money-big">
            {p.closed
              ? t("money.close.closedDay", { day: day(p.day) })
              : t("money.close.openDay", { day: day(p.day) })}
          </p>
          {!p.closed && p.day < p.today ? (
            <p className="money-note money-note--bad">{t("money.close.behind")}</p>
          ) : null}

          {p.closed ? (
            <div className="money-totals">
              <MoneyLine label={t("money.close.expected")} value={money(p.closed.expected)} />
              <MoneyLine label={t("money.close.counted")} value={money(p.closed.counted)} />
              <MoneyLine
                label={t("money.close.difference")}
                value={money(p.closed.difference)}
                strong
                tone={p.closed.difference !== 0 ? "danger" : "brand"}
              />
              <p className="money-muted">
                {[p.closed.by, formats.dateTime(p.closed.at), p.closed.reason]
                  .filter(Boolean)
                  .join(" · ")}
              </p>
            </div>
          ) : null}

          <MoneySection title={t("money.close.checklist")}>
            <ul className="money-checks">
              <CheckLine
                ok={!out.length}
                label={t("money.close.outWithStaff", { count: out.length })}
              >
                <JobLinks jobs={out} />
              </CheckLine>
              <CheckLine
                ok={!pending.length}
                label={t("money.close.numberPending", { count: pending.length })}
              >
                <JobLinks jobs={pending} />
              </CheckLine>
              <CheckLine
                ok={!fieldCash.length}
                label={t("money.close.fieldCash", {
                  amount: money(fieldCash.reduce((a, h) => a + Number(h.amount), 0)),
                })}
              >
                <Holders holders={fieldCash} money={money} />
              </CheckLine>
              <CheckLine
                ok={!driverCash.length}
                label={t("money.close.driverCash", {
                  amount: money(driverCash.reduce((a, h) => a + Number(h.amount), 0)),
                })}
              >
                <Holders holders={driverCash} money={money} />
              </CheckLine>
              <CheckLine ok label={t("money.close.corrections", { count: corrections.length })}>
                {corrections.length ? (
                  <ul className="money-sublist">
                    {corrections.map((x, i) => (
                      <li key={i}>
                        {[
                          t(`money.kind.${x.kind}`),
                          x.job_number,
                          money(x.amount),
                          formats.dateTime(x.at),
                        ]
                          .filter(Boolean)
                          .join(" · ")}
                      </li>
                    ))}
                  </ul>
                ) : null}
              </CheckLine>
            </ul>
            <p className="money-muted">{t("money.close.checklistHint")}</p>
          </MoneySection>

          {!p.closed ? (
            <form
              className="money-section money-form"
              onSubmit={(e) => {
                e.preventDefault();
                if (!countedOk) return;
                void run(() =>
                  actions.close({
                    branchId,
                    day: p.day,
                    countedAmount: counted,
                    differenceReason: diff !== 0 ? reason : null,
                    requestKey: key,
                  }),
                ).then((r) => r !== null && void reload(branchId, p.day));
              }}
            >
              <MoneyLine label={t("money.close.expected")} value={money(expected)} strong />
              <Field
                label={t("money.close.counted")}
                required
                error={counted.trim() && !countedOk ? t("money.errors.amount_invalid") : undefined}
              >
                <Input
                  value={counted}
                  inputMode="decimal"
                  mono
                  maxLength={13}
                  onChange={(e) => setCounted(e.target.value.replace(/[^0-9.,]/g, ""))}
                  autoComplete="off"
                />
              </Field>
              {countedOk && counted.trim() ? (
                <MoneyLine
                  label={t("money.close.difference")}
                  value={money(diff)}
                  strong
                  tone={diff !== 0 ? "danger" : "brand"}
                />
              ) : null}
              {countedOk && diff !== 0 ? (
                <Field label={t("money.close.reason")} required>
                  <Input
                    value={reason}
                    maxLength={300}
                    onChange={(e) => setReason(e.target.value)}
                  />
                </Field>
              ) : null}
              <MoneyErrors errors={errors} />
              <ActionButton
                busy={busy}
                doneLabel={false}
                type="submit"
                variant="primary"
                size="lg"
                disabled={!counted.trim() || !countedOk}
              >
                {t("money.close.closeButton", { day: day(p.day) })}
              </ActionButton>
            </form>
          ) : p.open_day !== p.day ? (
            <Button variant="secondary" onClick={() => void reload(branchId, null)}>
              {t("money.close.goOpen", { day: day(p.open_day) })}
            </Button>
          ) : null}

          {p.recent_closes.length ? (
            <MoneySection title={t("money.close.recent")}>
              <ul className="money-list">
                {p.recent_closes.map((r) => (
                  <li key={r.day} className="money-item">
                    <div className="money-item__main">
                      <button
                        type="button"
                        className="money-linklike"
                        onClick={() => void reload(branchId, r.day)}
                      >
                        {day(r.day)}
                      </button>
                      <span
                        className={`money-amount${r.difference !== 0 ? " money-amount--minus" : ""}`}
                      >
                        {r.difference === 0 ? t("money.close.matched") : money(r.difference)}
                      </span>
                    </div>
                  </li>
                ))}
              </ul>
            </MoneySection>
          ) : null}
        </>
      )}
    </div>
  );
}

function CheckLine({ ok, label, children }: { ok: boolean; label: string; children?: ReactNode }) {
  return (
    <li className="money-check">
      <Badge tone={ok ? "brand" : "warn"} glyph={<Icon name={ok ? "check" : "alert"} size={12} />}>
        {ok ? t("money.close.ok") : t("money.close.look")}
      </Badge>
      <span>{label}</span>
      {children}
    </li>
  );
}

function JobLinks({ jobs }: { jobs: JobRef[] }) {
  if (!jobs.length) return null;
  return (
    <span className="money-joblinks">
      {jobs.slice(0, 30).map((j) => (
        <span key={j.id}>
          <Link href={`/jobs/${j.id}`} className="money-mono">
            {j.job_number}
          </Link>
          {j.person_name ? ` ${j.person_name}` : null}
        </span>
      ))}
      {jobs.length > 30 ? (
        <span className="money-muted">{t("money.close.more", { count: jobs.length - 30 })}</span>
      ) : null}
    </span>
  );
}

function Holders({ holders, money }: { holders: Holder[]; money: (n: number) => string }) {
  if (!holders.length) return null;
  return (
    <ul className="money-sublist">
      {holders.map((h, i) => (
        <li key={i}>
          {h.name} · {money(h.amount)}
        </li>
      ))}
    </ul>
  );
}
