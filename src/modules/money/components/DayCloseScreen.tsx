"use client";

import Link from "next/link";
import { useRef, useState, type ReactNode } from "react";
import { ActionButton, Button, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import {
  DAY_GROUPS,
  difference,
  parseAmount,
  type DayChecklist,
  type DayClosePreview,
  type DayGroup,
  type GroupAnswer,
  type MoneyBranch,
  type MoneyResult,
} from "../model";
import { MoneyErrors, MoneyLine, MoneySection, newKey, useAction } from "./shared";

type Job = { id: string; job_number: string; person_name?: string | null };
type Answers = Partial<Record<DayGroup, GroupAnswer>>;

const add = (rows: Array<{ amount: number }> | undefined) =>
  (rows ?? []).reduce((sum, r) => sum + Number(r.amount), 0);

/** Whether a closed day holds this group: days closed before the groups existed kept fewer figures. */
const isKept = (group: DayGroup, c: DayChecklist): boolean =>
  ({
    orders: c.finished ?? c.unfinished ?? c.out_with_staff ?? c.in_progress,
    billed: c.billed,
    received: c.received,
    tips: c.tips,
    handed_over: c.handed_over,
    held: c.field_cash ?? c.driver_cash,
    receivables: c.receivables,
  })[group] !== undefined;

/** A group is settled when it was confirmed, or when what differs is written down. */
const isSettled = (a: GroupAnswer | undefined) => Boolean(a && (a.ok || a.reason?.trim()));

/**
 * Day-end close (docs/bills-and-day-close.md): one per branch per day. The person confirms each
 * group of figures or says what differs, and counts the desk cash; a difference needs a reason. If
 * a figure changes while the page is open, the close is refused and the new figures are shown. A
 * closed day never changes; money recorded after it goes to the next day.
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
      figures: string | null;
      groups: Answers;
      requestKey: string;
    }) => Promise<MoneyResult<unknown>>;
  };
}) {
  const [branchId, setBranchId] = useState(initialBranchId);
  const [p, setP] = useState(initial);
  const [counted, setCounted] = useState("");
  const [reason, setReason] = useState("");
  const [answers, setAnswers] = useState<Answers>({});
  const [key, setKey] = useState(newKey);
  const { busy, errors, setErrors, run } = useAction(false);
  const formats = useFormats();
  const money = (n: number) => formats.money(n, currency);
  const closable = branches.filter((b) => b.can_close);

  // Only the latest choice may land; the old day stays, dimmed, until it does (25.6).
  const latest = useRef(0);
  const [loading, setLoading] = useState(false);
  const heading = useRef<HTMLHeadingElement>(null);
  const reload = async (id: string, day: string | null) => {
    const ticket = ++latest.current;
    setLoading(true);
    const next = await actions.load({ branchId: id, day }).catch(() => null);
    if (ticket !== latest.current) return;
    setLoading(false);
    if (!next) {
      // What was open stays, and the choice goes back to it.
      setBranchId(p?.branch_id ?? id);
      setErrors(["failed"]);
      return;
    }
    setBranchId(id);
    setP(next);
    setCounted("");
    setReason("");
    setAnswers({});
    setKey(newKey());
  };

  const choose = (id: string, day: string | null) => {
    setErrors([]);
    return reload(id, day);
  };

  const day = formats.day;
  // A day to come cannot be closed, so it is never offered (DL-5711).
  const lastDay = p && p.open_day > p.today ? p.today : (p?.open_day ?? "");
  const isTodayClosed = Boolean(p?.closed) && p?.day === p?.today;
  const c = p?.checklist ?? {};
  const expected = Number(c.expected_desk_cash ?? 0);
  const countedOk = /^0+(\.0{1,2})?$/.test(counted.trim()) || parseAmount(counted) !== null;
  const diff = countedOk ? difference(Number(counted.replace(/,/g, "")), expected) : 0;
  const pending = c.number_pending ?? [];
  const corrections = c.corrections ?? [];
  const canClose =
    Boolean(counted.trim()) &&
    countedOk &&
    (diff === 0 || Boolean(reason.trim())) &&
    DAY_GROUPS.every((g) => isSettled(answers[g]));

  const close = async () => {
    if (!p || !canClose || loading) return;
    // The figures moved on, or someone else closed the day: show it as it is now.
    let isStale = false;
    const closed = await run(async () => {
      const r = await actions.close({
        branchId,
        day: p.day,
        countedAmount: counted,
        differenceReason: diff !== 0 ? reason : null,
        figures: c.figures ?? null,
        groups: answers,
        requestKey: key,
      });
      isStale = !r.ok && r.errors.some((e) => e === "figures_changed" || e === "day_closed");
      return r;
    });
    if (closed !== null || isStale) await reload(branchId, p.day);
  };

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
                void choose(e.target.value, null);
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
              max={lastDay}
              onChange={(e) => {
                if (/^\d{4}-\d{2}-\d{2}$/.test(e.target.value) && e.target.value <= lastDay)
                  void choose(branchId, e.target.value);
              }}
            />
          </Field>
        ) : null}
      </div>

      {!p ? (
        // A location that may be closed but shows nothing was not loaded; try the choice again.
        closable.length ? (
          <MoneyErrors errors={["failed"]} />
        ) : (
          <p className="money-muted">{t("money.close.notAllowed")}</p>
        )
      ) : (
        <>
          <h2 ref={heading} tabIndex={-1} className="money-big">
            {isTodayClosed
              ? t("money.close.closedToday")
              : p.closed
                ? t("money.close.closedDay", { day: day(p.day) })
                : t("money.close.openDay", { day: day(p.day) })}
          </h2>
          {isTodayClosed ? (
            <p className="money-muted">{t("money.close.countsFor", { day: day(p.open_day) })}</p>
          ) : null}
          {p.closed || errors.includes("failed") ? <MoneyErrors errors={errors} /> : null}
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
            {p.closed ? null : <p className="money-muted">{t("money.close.intro")}</p>}
            <ul className="money-groups">
              {DAY_GROUPS.map((group) => (
                <DayGroupCard
                  key={group}
                  group={group}
                  answer={p.closed ? p.closed.groups?.[group] : answers[group]}
                  disabled={loading || busy}
                  onAnswer={
                    p.closed ? null : (answer) => setAnswers((all) => ({ ...all, [group]: answer }))
                  }
                >
                  {p.closed && !isKept(group, c) ? (
                    <p className="money-muted">{t("money.close.notKept")}</p>
                  ) : (
                    <GroupFigures group={group} c={c} money={money} />
                  )}
                </DayGroupCard>
              ))}
            </ul>
            {pending.length ? (
              <div className="money-note">
                {t("money.close.numberPending", { count: pending.length })}
                <JobLinks jobs={pending} />
              </div>
            ) : null}
            {corrections.length ? (
              <div className="money-note">
                {t("money.close.corrections", { count: corrections.length })}
                <ul className="money-sublist">
                  {corrections.map((x, i) => (
                    <li key={i}>
                      {[
                        t(`money.kind.${x.kind}`),
                        x.job_number ?? x.package,
                        money(x.amount),
                        formats.dateTime(x.at),
                      ]
                        .filter(Boolean)
                        .join(" · ")}
                    </li>
                  ))}
                </ul>
              </div>
            ) : null}
          </MoneySection>

          {!p.closed ? (
            <form
              className="money-section money-form"
              onSubmit={(e) => {
                e.preventDefault();
                void close();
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
              {errors.includes("failed") ? null : <MoneyErrors errors={errors} />}
              <ActionButton
                busy={busy}
                doneLabel={false}
                type="submit"
                variant="primary"
                size="lg"
                disabled={!canClose || loading}
              >
                {t("money.close.closeButton", { day: day(p.day) })}
              </ActionButton>
            </form>
          ) : p.open_day <= p.today && p.open_day !== p.day ? (
            <Button
              variant="secondary"
              disabled={loading}
              onClick={() => void choose(branchId, null).then(() => heading.current?.focus())}
            >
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
                        className="money-linklike money-tap"
                        onClick={() => void choose(branchId, r.day)}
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

function DayGroupCard({
  group,
  answer,
  disabled,
  onAnswer,
  children,
}: {
  group: DayGroup;
  answer: GroupAnswer | undefined;
  /** While another day or location is opening, or the close is being saved. */
  disabled: boolean;
  /** Null once the day is closed: what was confirmed is shown and cannot change. */
  onAnswer: ((answer: GroupAnswer | undefined) => void) | null;
  children: ReactNode;
}) {
  const name = t(`money.close.group.${group}`);
  const isDiffering = answer?.ok === false;
  // The two small buttons replace each other, so the keyboard moves with them.
  const card = useRef<HTMLLIElement>(null);
  const moveTo = (what: string) =>
    requestAnimationFrame(() => card.current?.querySelector<HTMLElement>(what)?.focus());
  return (
    <li ref={card} className="money-group">
      {onAnswer ? (
        <Toggle
          label={name}
          checked={answer?.ok ?? false}
          disabled={disabled}
          onChange={(on) => onAnswer(on ? { ok: true } : undefined)}
          stateWords={[t("money.close.confirmed"), t("money.close.notConfirmed")]}
        />
      ) : (
        <h3 className="money-group__title">{name}</h3>
      )}
      {children}
      {isDiffering && !onAnswer ? (
        <p className="money-note money-note--bad">{answer.reason}</p>
      ) : null}
      {onAnswer && isDiffering ? (
        <>
          <Field label={t("money.close.whatDiffers", { group: name })} required>
            <Input
              value={answer.reason ?? ""}
              disabled={disabled}
              maxLength={300}
              onChange={(e) => onAnswer({ ok: false, reason: e.target.value })}
            />
          </Field>
          <Button
            variant="ghost"
            size="sm"
            disabled={disabled}
            onClick={() => {
              onAnswer(undefined);
              moveTo("[role=switch]");
            }}
          >
            {t("money.close.notDiffers")}
          </Button>
        </>
      ) : null}
      {onAnswer && !answer ? (
        <Button
          variant="ghost"
          size="sm"
          aria-label={t("money.close.differsIn", { group: name })}
          disabled={disabled}
          onClick={() => {
            onAnswer({ ok: false, reason: "" });
            moveTo("input");
          }}
        >
          {t("money.close.differs")}
        </Button>
      ) : null}
    </li>
  );
}

function GroupFigures({
  group,
  c,
  money,
}: {
  group: DayGroup;
  c: DayChecklist;
  money: (n: number) => string;
}) {
  const hint = (key: string) => <p className="money-muted">{t(`money.close.${key}`)}</p>;
  switch (group) {
    case "orders": {
      // A day closed before the groups existed kept only the orders that were out (DL-5411).
      const out = c.out_with_staff ?? c.in_progress ?? [];
      if (!c.finished && !c.unfinished)
        return (
          <>
            <p>{t("money.close.outWithStaff", { count: out.length })}</p>
            <JobLinks jobs={out} />
          </>
        );
      // An order that is out is named with the person who has it.
      const holder = new Map(out.map((j) => [j.id, j.person_name]));
      const open = (c.unfinished ?? []).map((j) => ({ ...j, person_name: holder.get(j.id) }));
      return (
        <>
          <p>{t("money.close.finished", { count: c.finished?.length ?? 0 })}</p>
          <p>{t("money.close.unfinished", { count: c.unfinished?.length ?? 0 })}</p>
          <JobLinks jobs={open} />
          {open.length ? hint("unfinishedHint") : null}
        </>
      );
    }
    case "billed":
      return (
        <>
          <MoneyLine label={t("money.close.invoices")} value={money(c.billed?.invoices ?? 0)} />
          <MoneyLine
            label={t("money.close.deliveryFees")}
            value={money(c.billed?.delivery_fees ?? 0)}
          />
          {Number(c.billed?.surcharges) ? (
            <MoneyLine
              label={t("money.close.surcharges")}
              value={money(c.billed?.surcharges ?? 0)}
            />
          ) : null}
          {Number(c.billed?.cancelled) ? (
            <MoneyLine
              label={t("money.close.billedCancelled")}
              value={money(c.billed?.cancelled ?? 0)}
            />
          ) : null}
        </>
      );
    case "received":
      return c.received?.length ? (
        <>
          {c.received.map((m) => (
            <MoneyLine key={m.mode_id} label={m.name} value={money(m.amount)} />
          ))}
          <MoneyLine label={t("money.close.total")} value={money(add(c.received))} strong />
        </>
      ) : (
        hint("nothingReceived")
      );
    case "tips":
      return (
        <>
          <MoneyLine label={t("money.close.total")} value={money(c.tips ?? 0)} />
          {hint("tipsHint")}
        </>
      );
    case "handed_over":
      return (
        <>
          <MoneyLine label={t("money.close.total")} value={money(c.handed_over ?? 0)} />
          {hint("handedOverHint")}
        </>
      );
    case "held": {
      const staff = c.field_cash ?? [];
      const drivers = c.driver_cash ?? [];
      if (!staff.length && !drivers.length) return hint("nobodyHolds");
      return (
        <>
          <MoneyLine
            label={t("money.close.total")}
            value={money(add(staff) + add(drivers))}
            strong
          />
          <Holders holders={staff} money={money} />
          {staff.length ? hint("heldHint") : null}
          <Holders holders={drivers} money={money} />
          {drivers.length ? hint("callDrivers") : null}
        </>
      );
    }
    case "receivables":
      return (
        <>
          <MoneyLine
            label={t("money.close.owes", { count: c.receivables?.count ?? 0 })}
            value={money(c.receivables?.amount ?? 0)}
          />
          {c.give_back?.length ? (
            <>
              <MoneyLine label={t("money.close.giveBack")} value={money(add(c.give_back))} />
              <ul className="money-sublist">
                {c.give_back.map((j) => (
                  <li key={j.id}>
                    <Link className="money-tap" href={`/jobs/${j.id}`}>
                      {j.job_number} · {money(j.amount)}
                    </Link>
                    {Number(j.other ?? 0) > 0 ? (
                      <p className="money-muted">
                        {t("money.panel.notMoney", { amount: money(j.other!) })}
                      </p>
                    ) : null}
                  </li>
                ))}
              </ul>
            </>
          ) : null}
        </>
      );
  }
}

function JobLinks({ jobs }: { jobs: Job[] }) {
  if (!jobs.length) return null;
  return (
    <span className="money-joblinks">
      {jobs.slice(0, 30).map((j) => (
        <span key={j.id}>
          <Link href={`/jobs/${j.id}`} className="money-mono money-tap">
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

function Holders({
  holders,
  money,
}: {
  holders: NonNullable<DayChecklist["driver_cash"]>;
  money: (n: number) => string;
}) {
  if (!holders.length) return null;
  return (
    <ul className="money-sublist">
      {holders.map((h, i) => (
        <li key={i}>
          {[
            h.name,
            money(h.amount),
            h.overdue_amount ? t("money.close.overdue", { amount: money(h.overdue_amount) }) : null,
          ]
            .filter(Boolean)
            .join(" · ")}
          {h.mobile ? (
            <>
              {" · "}
              <a className="money-tap" href={`tel:${h.mobile}`}>
                {h.mobile}
              </a>
            </>
          ) : null}
        </li>
      ))}
    </ul>
  );
}
