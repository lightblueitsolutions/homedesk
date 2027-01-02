"use client";

import { useCallback, useEffect, useId, useMemo, useRef, useState } from "react";
import { Icon, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  cleanAmount,
  levelAt,
  nextLevel,
  salesAt,
  startingJobs,
  totalPay,
  type CalcErrorKey,
  type CalcOptions,
  type Department,
  type CalcResult,
  type Month,
  type Plan,
} from "../model";
import "./calculator.css";
import { useFormats } from "@/core/regional/RegionalProvider";

type LoadMonth = (input: {
  ruleId: string;
  workspaceId: string;
  avgSale: string;
}) => Promise<CalcResult<Month>>;

/** A number that glides to its new value (instantly when the person prefers less motion). */
function useGlide(target: number): number {
  const [shown, setShown] = useState(target);
  const from = useRef(target);
  useEffect(() => {
    const reduce =
      typeof window !== "undefined" &&
      window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
    const duration = reduce ? 0 : 320;
    // Timed from the first frame, on the frames' own clock (it can differ from performance.now()).
    let start = -1;
    const a = from.current;
    let raf = 0;
    const step = (now: number) => {
      if (start < 0) start = now;
      const p = duration === 0 ? 1 : Math.min(1, Math.max(0, (now - start) / duration));
      const v = a + (target - a) * (1 - Math.pow(1 - p, 3));
      from.current = v;
      setShown(v);
      if (p < 1) raf = requestAnimationFrame(step);
    };
    raf = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf);
  }, [target]);
  return shown;
}

/**
 * The incentive calculator: pick a department and one of your plans, slide the jobs of a month,
 * and see the month's incentive (and, with a fixed pay typed in, the month's total pay) change as
 * you slide. Every amount is the server's, worked out from the plan's own rules.
 */
export function CalculatorScreen({
  options,
  currency,
  dayOfMonth,
  daysInMonth,
  loadMonth,
  initialMonth,
  settingsHref,
}: {
  options: CalcOptions | null;
  /** The first plan's month, worked out on the server with the page. */
  initialMonth: Month | null;
  currency: string;
  dayOfMonth: number;
  daysInMonth: number;
  loadMonth: LoadMonth;
  settingsHref?: string;
}) {
  const formats = useFormats();
  const departments = options?.departments ?? [];
  const [deptId, setDeptId] = useState(departments[0]?.id ?? "");
  const dept = departments.find((d) => d.id === deptId) ?? departments[0];
  const [planId, setPlanId] = useState(dept?.plans[0]?.rule_id ?? "");
  const plan: Plan | undefined = dept?.plans.find((p) => p.rule_id === planId) ?? dept?.plans[0];

  const [avgSale, setAvgSale] = useState(
    initialMonth?.needs_sale && initialMonth.avg_sale > 0 ? String(initialMonth.avg_sale) : "",
  );
  const [basePay, setBasePay] = useState("");
  const [month, setMonth] = useState<Month | null>(initialMonth);
  const [jobs, setJobs] = useState(() =>
    initialMonth && plan
      ? startingJobs(plan, initialMonth.max, initialMonth.levels, dayOfMonth, daysInMonth)
      : 0,
  );
  const [errors, setErrors] = useState<CalcErrorKey[]>(plan && !initialMonth ? ["failed"] : []);
  const [busy, setBusy] = useState(false);
  const lastPlan = useRef(
    initialMonth ? `${initialMonth.rule_id}:${initialMonth.workspace_id}` : "",
  );
  const avgTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const ids = { base: useId(), avg: useId(), slider: useId() };

  const avgValid = cleanAmount(avgSale) !== null;
  const baseValid = cleanAmount(basePay) !== null;

  // Only the newest request's answer is shown: a slow earlier answer (another plan, or an
  // average typed before) is dropped, so one plan's month never shows under another's name.
  const latest = useRef(0);
  const fetchMonth = useCallback(
    async (p: Plan, workspaceId: string, avg: string) => {
      const ticket = ++latest.current;
      setBusy(true);
      const r = await loadMonth({ ruleId: p.rule_id, workspaceId, avgSale: avg }).catch(
        () => ({ ok: false, errors: ["failed"] }) as CalcResult<Month>,
      );
      if (ticket !== latest.current) return;
      setBusy(false);
      if (!r.ok) {
        setErrors(r.errors);
        // The figures of the same plan may stay; another plan's never do.
        setMonth((m) => (m?.rule_id === p.rule_id && m.workspace_id === workspaceId ? m : null));
        return;
      }
      setErrors([]);
      setMonth(r.data);
      const key = `${p.rule_id}:${workspaceId}`;
      if (lastPlan.current !== key) {
        lastPlan.current = key;
        setJobs(startingJobs(p, r.data.max, r.data.levels, dayOfMonth, daysInMonth));
      } else {
        setJobs((j) => Math.min(j, r.data.max));
      }
      // The person's own average fills an empty box, never one in which something was typed.
      if (avg === "" && r.data.needs_sale && r.data.avg_sale > 0)
        setAvgSale((typed) => (cleanAmount(typed) === "" ? String(r.data.avg_sale) : typed));
    },
    [loadMonth, dayOfMonth, daysInMonth],
  );

  // A new plan: start again from the person's own average.
  const choose = (d: Department, p: Plan | undefined) => {
    setDeptId(d.id);
    setPlanId(p?.rule_id ?? "");
    if (!p) return;
    if (avgTimer.current) clearTimeout(avgTimer.current);
    setAvgSale("");
    void fetchMonth(p, d.id, "");
  };

  // A changed average sale: ask again after the person stops typing.
  const changeAvg = (value: string) => {
    setAvgSale(value);
    if (avgTimer.current) clearTimeout(avgTimer.current);
    const clean = cleanAmount(value);
    if (!plan || !dept) return;
    // An answer still on its way is for the amount that was in the box before: it no longer counts.
    latest.current++;
    const isShown = month?.rule_id === plan.rule_id && month.workspace_id === dept.id;
    // No amount yet ("5000."): the figures of this plan stay as they are.
    if (clean === null && isShown) {
      setBusy(false);
      return;
    }
    // Emptied, or no amount yet under a plan that is still on its way: the person's own average.
    if (!clean) {
      avgTimer.current = setTimeout(() => void fetchMonth(plan, dept.id, ""), 450);
      return;
    }
    if (isShown && Number(clean) === month.avg_sale) {
      setBusy(false);
      return;
    }
    avgTimer.current = setTimeout(() => void fetchMonth(plan, dept.id, clean), 450);
  };
  useEffect(
    () => () => {
      if (avgTimer.current) clearTimeout(avgTimer.current);
    },
    [],
  );

  const incentive = month ? (month.curve[Math.min(jobs, month.curve.length - 1)] ?? 0) : 0;
  const total =
    month && baseValid ? totalPay(month.curve, jobs, cleanAmount(basePay) ?? "") : incentive;
  const shownIncentive = useGlide(Number(incentive));
  const shownTotal = useGlide(Number(total));
  const level = month ? levelAt(month.levels, jobs) : null;
  const next = month ? nextLevel(month, jobs) : null;
  const perJobNow = month && jobs > 0 ? (month.per_job[jobs - 1] ?? 0) : 0;
  const levelNumber = (l: { from_job: number } | null) =>
    l && month ? month.levels.findIndex((x) => x.from_job === l.from_job) + 1 : 0;
  const hasLevels = (month?.levels.length ?? 0) > 1;
  const money = (n: number) => formats.money(n, currency, { trim: true });
  // A plan that looks at sales: the month's sales stand at the slider and move with it.
  const sales = month ? salesAt(month, jobs) : null;
  const salesText =
    month && sales !== null
      ? t("incentiveCalculator.salesAt", {
          amount: money(sales),
          each: money(Number(month.avg_sale)),
        })
      : "";
  const fill = month ? (jobs / month.max) * 100 : 0;

  if (!options) {
    return (
      <div className="app-stack ic-screen">
        <PageHeader title={t("incentiveCalculator.title")} />
        <p className="ic-muted">{t("incentiveCalculator.notAllowed")}</p>
      </div>
    );
  }
  if (!options.is_on && !options.is_manager) {
    return (
      <div className="app-stack ic-screen">
        <PageHeader title={t("incentiveCalculator.title")} />
        <p className="ic-muted">{t("incentiveCalculator.off")}</p>
      </div>
    );
  }

  return (
    <div className="app-stack ic-screen" aria-busy={busy}>
      <PageHeader
        title={t("incentiveCalculator.title")}
        meta={<span className="ic-muted">{t("incentiveCalculator.subtitle")}</span>}
      />
      {!options.is_on ? (
        <p className="ic-banner" role="note">
          {t("incentiveCalculator.offForStaff")}{" "}
          {settingsHref ? <a href={settingsHref}>{t("incentiveCalculator.openSettings")}</a> : null}
        </p>
      ) : null}

      {!departments.length || !plan || !dept ? (
        <div className="ic-empty">
          <Icon name="spark" size={28} />
          <p>{t("incentiveCalculator.noPlans")}</p>
        </div>
      ) : (
        <div className="ic-grid">
          <section className="ic-pick" aria-label={t("incentiveCalculator.pickLabel")}>
            {departments.length > 1 ? (
              <div
                className="ic-chips"
                role="group"
                aria-label={t("incentiveCalculator.department")}
              >
                <span className="ic-chips__label">{t("incentiveCalculator.department")}</span>
                <div className="ic-chips__row">
                  {departments.map((d) => (
                    <button
                      key={d.id}
                      type="button"
                      className="ic-chip"
                      aria-pressed={d.id === dept.id}
                      onClick={() => choose(d, d.plans[0])}
                    >
                      {d.name}
                    </button>
                  ))}
                </div>
              </div>
            ) : (
              <p className="ic-chips__label">
                {t("incentiveCalculator.department")}
                {": "}
                <strong>{dept.name}</strong>
              </p>
            )}
            <div className="ic-chips" role="group" aria-label={t("incentiveCalculator.plan")}>
              <span className="ic-chips__label">{t("incentiveCalculator.plan")}</span>
              <div className="ic-chips__row">
                {dept.plans.map((p) => (
                  <button
                    key={p.rule_id}
                    type="button"
                    className="ic-chip"
                    aria-pressed={p.rule_id === plan.rule_id}
                    onClick={() => choose(dept, p)}
                  >
                    {p.name}
                  </button>
                ))}
              </div>
              <span className="ic-muted ic-small">
                {t(`incentiveCalculator.basis.${plan.basis}`)}
              </span>
            </div>
          </section>

          {/* No figures at all when the plan's month could not be read, and never a zero instead. */}
          {month ? (
            <>
              <section className="ic-hero" aria-live="polite" aria-atomic="true">
                <p className="ic-hero__label">{t("incentiveCalculator.heroLabel", { jobs })}</p>
                <p className="ic-hero__amount" data-testid="ic-incentive">
                  {money(Math.round(shownIncentive))}
                </p>
                <p className="ic-hero__sub">
                  {jobs > 0
                    ? t("incentiveCalculator.perJobNow", { amount: money(perJobNow) })
                    : t("incentiveCalculator.slideToStart")}
                  {hasLevels && level ? (
                    <span className="ic-level">
                      {t("incentiveCalculator.level", { n: levelNumber(level) })}
                    </span>
                  ) : null}
                </p>

                <div className="ic-slider">
                  <label htmlFor={ids.slider} className="ic-slider__label">
                    {t("incentiveCalculator.jobsLabel")}
                    <strong className="ic-slider__value">{jobs}</strong>
                  </label>
                  {salesText ? (
                    <p className="ic-slider__sales" data-testid="ic-sales">
                      {salesText}
                    </p>
                  ) : null}
                  <div className="ic-slider__row">
                    <button
                      type="button"
                      className="ic-step"
                      aria-label={t("incentiveCalculator.fewer")}
                      disabled={jobs <= 0}
                      onClick={() => setJobs((j) => Math.max(0, j - 1))}
                    >
                      {"−"}
                    </button>
                    <div className="ic-track">
                      <input
                        id={ids.slider}
                        type="range"
                        min={0}
                        max={month.max}
                        step={1}
                        value={jobs}
                        onChange={(e) => setJobs(Number(e.target.value))}
                        style={{ ["--ic-fill" as string]: `${fill}%` }}
                        aria-valuetext={[
                          t("incentiveCalculator.sliderValue", {
                            jobs,
                            amount: money(Number(incentive)),
                          }),
                          salesText,
                        ]
                          .filter(Boolean)
                          .join(", ")}
                      />
                      {hasLevels ? (
                        <div className="ic-ticks" aria-hidden="true">
                          {month.levels.slice(1).map((l) => (
                            <span
                              key={l.from_job}
                              className="ic-tick"
                              data-reached={jobs >= l.from_job}
                              style={{ left: `${(l.from_job / month.max) * 100}%` }}
                            >
                              <span className="ic-tick__mark" />
                              <span className="ic-tick__text">{l.from_job}</span>
                            </span>
                          ))}
                        </div>
                      ) : null}
                    </div>
                    <button
                      type="button"
                      className="ic-step"
                      aria-label={t("incentiveCalculator.more")}
                      disabled={jobs >= month.max}
                      onClick={() => setJobs((j) => Math.min(month.max, j + 1))}
                    >
                      {"+"}
                    </button>
                  </div>
                  {month.jobs_this_month ? (
                    <p className="ic-hero__sofar">
                      {t("incentiveCalculator.soFar", { jobs: month.jobs_this_month })}
                    </p>
                  ) : null}
                </div>
              </section>

              <section className={next ? "ic-next" : "ic-next ic-next--top"} aria-live="polite">
                <Icon name={next ? "spark" : "check"} size={22} />
                {next ? (
                  <div>
                    <p className="ic-next__head">
                      {t("incentiveCalculator.nextAway", {
                        jobs: next.jobsAway,
                        n: levelNumber(next.level),
                      })}
                    </p>
                    <p>
                      {t("incentiveCalculator.nextGain", {
                        amount: money(next.gain),
                        perJob: money(next.perJob),
                      })}
                    </p>
                    <button type="button" className="ic-link" onClick={() => setJobs(next.atJob)}>
                      {t("incentiveCalculator.showMe", { jobs: next.atJob })}
                    </button>
                  </div>
                ) : (
                  <div>
                    <p className="ic-next__head">
                      {hasLevels
                        ? t("incentiveCalculator.topLevel")
                        : t("incentiveCalculator.everyJob")}
                    </p>
                    <p>
                      {t("incentiveCalculator.everyExtra", {
                        amount: money(month.per_job[Math.max(0, jobs - 1)] ?? perJobNow),
                      })}
                    </p>
                  </div>
                )}
              </section>

              <section className="ic-inputs">
                {month.needs_sale ? (
                  <div className="ic-field">
                    <label htmlFor={ids.avg}>{t("incentiveCalculator.avgSale")}</label>
                    <input
                      id={ids.avg}
                      inputMode="decimal"
                      autoComplete="off"
                      value={avgSale}
                      placeholder="0"
                      onChange={(e) => changeAvg(e.target.value)}
                      aria-invalid={!avgValid}
                    />
                    <span className="ic-muted ic-small">
                      {avgValid
                        ? t("incentiveCalculator.avgSaleHint")
                        : t("incentiveCalculator.errors.amount_invalid")}
                    </span>
                  </div>
                ) : null}
                <div className="ic-field">
                  <label htmlFor={ids.base}>{t("incentiveCalculator.basePay")}</label>
                  <input
                    id={ids.base}
                    inputMode="decimal"
                    autoComplete="off"
                    value={basePay}
                    placeholder="0"
                    onChange={(e) => setBasePay(e.target.value)}
                    aria-invalid={!baseValid}
                  />
                  <span className="ic-muted ic-small">
                    {baseValid
                      ? t("incentiveCalculator.basePayHint")
                      : t("incentiveCalculator.errors.amount_invalid")}
                  </span>
                </div>
                <div className="ic-total" aria-live="polite">
                  <span className="ic-total__label">
                    {t("incentiveCalculator.totalLabel", { jobs })}
                  </span>
                  <span className="ic-total__amount" data-testid="ic-total">
                    {money(Math.round(shownTotal))}
                  </span>
                  <span className="ic-total__parts">
                    {t("incentiveCalculator.totalParts", {
                      base: money(Number(cleanAmount(basePay) || 0)),
                      incentive: money(Number(incentive)),
                    })}
                  </span>
                </div>
              </section>

              <section className="ic-chart">
                <h2 className="ic-chart__title">{t("incentiveCalculator.chartTitle")}</h2>
                <PayChart month={month} jobs={jobs} onPick={setJobs} money={money} />
              </section>
            </>
          ) : null}
        </div>
      )}

      {errors.length ? (
        <div className="ic-errors" role="alert">
          {errors.map((e) => (
            <p key={e}>{t(`incentiveCalculator.errors.${e}`)}</p>
          ))}
        </div>
      ) : null}

      <p className="ic-note">
        <strong>{t("incentiveCalculator.previewOnly")}</strong>{" "}
        {t("incentiveCalculator.assumptions")}
      </p>
    </div>
  );
}

/** Monthly incentive by jobs: one bar per number of jobs, the chosen one highlighted. */
function PayChart({
  month,
  jobs,
  onPick,
  money,
}: {
  month: Month;
  jobs: number;
  onPick: (n: number) => void;
  money: (n: number) => string;
}) {
  const [hover, setHover] = useState<number | null>(null);
  const W = 600;
  const H = 180;
  const n = month.curve.length - 1;
  const top = Math.max(1, ...month.curve.map(Number));
  const slot = W / Math.max(1, n);
  const gap = slot > 6 ? 2 : 0;
  const bars = useMemo(
    () =>
      month.curve.slice(1).map((v, i) => {
        const h = Math.max(Number(v) > 0 ? 2 : 0, (Number(v) / top) * (H - 8));
        return { k: i + 1, x: i * slot + gap / 2, w: Math.max(1, slot - gap), h, v: Number(v) };
      }),
    [month.curve, top, slot, gap],
  );
  const shown = hover ?? jobs;
  return (
    <div className="ic-chart__box">
      <p className="ic-chart__readout" aria-live="polite">
        {t("incentiveCalculator.chartReadout", {
          jobs: shown,
          amount: money(Number(month.curve[shown] ?? 0)),
        })}
      </p>
      <svg
        viewBox={`0 0 ${W} ${H}`}
        preserveAspectRatio="none"
        className="ic-chart__svg"
        role="img"
        aria-label={t("incentiveCalculator.chartAlt", {
          max: n,
          amount: money(Number(month.curve[n] ?? 0)),
        })}
        onMouseLeave={() => setHover(null)}
      >
        {month.levels.slice(1).map((l, i) => (
          <rect
            key={l.from_job}
            className={i % 2 === 0 ? "ic-band" : "ic-band ic-band--alt"}
            x={(l.from_job - 1) * slot}
            y={0}
            width={W - (l.from_job - 1) * slot}
            height={H}
          />
        ))}
        {bars.map((b) => (
          <rect
            key={b.k}
            x={b.x}
            y={H - b.h}
            width={b.w}
            height={b.h}
            rx={b.w > 6 ? 3 : 0}
            className={
              b.k === jobs ? "ic-bar ic-bar--on" : b.k < jobs ? "ic-bar ic-bar--done" : "ic-bar"
            }
          />
        ))}
        {bars.map((b) => (
          <rect
            key={`hit-${b.k}`}
            x={b.k === 1 ? 0 : b.x - gap / 2}
            y={0}
            width={slot}
            height={H}
            fill="transparent"
            onMouseEnter={() => setHover(b.k)}
            onClick={() => onPick(b.k)}
          />
        ))}
      </svg>
      <div className="ic-chart__axis" aria-hidden="true">
        <span>{0}</span>
        <span>{n}</span>
      </div>
    </div>
  );
}
