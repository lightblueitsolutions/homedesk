"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  weekProblems,
  type BranchHoursErrorKey,
  type BranchHoursResult,
  type DayHours,
  type Holiday,
} from "../model";
import "./branch-hours.css";
import { useFormats } from "@/core/regional/RegionalProvider";

const DEFAULT_OPENS = "09:00";
const DEFAULT_CLOSES = "21:00";

function Errors({ errors }: { errors: BranchHoursErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="bh-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`branchHours.errors.${e}`)}</p>
      ))}
    </div>
  );
}

/**
 * Opening hours and holidays of one branch (Phase 2 section 3.1), on the branch detail page. The
 * Owner and the branch's manager edit; the page shows it only to them, and the database checks
 * again. One toggle per weekday, opening and closing time for open days, and a holiday list.
 */
export function BranchHoursPanel({
  branchId,
  initialWeek,
  holidays,
  today,
  lastHolidayDay,
  saveWeek,
  addHoliday,
  removeHoliday,
}: {
  branchId: string;
  initialWeek: DayHours[];
  holidays: Holiday[];
  today: string;
  lastHolidayDay: string;
  saveWeek: WithKey<
    (input: {
      branchId: string;
      days: DayHours[];
    }) => Promise<BranchHoursResult<{ changed_days: number }>>
  >;
  addHoliday: WithKey<
    (input: {
      branchId: string;
      on: string;
      name: string;
    }) => Promise<BranchHoursResult<{ holiday_id: string }>>
  >;
  removeHoliday: WithKey<
    (input: {
      branchId: string;
      holidayId: string;
    }) => Promise<BranchHoursResult<{ holiday_id: string }>>
  >;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [week, setWeek] = useState<DayHours[]>(initialWeek);
  const [weekErrors, setWeekErrors] = useState<BranchHoursErrorKey[]>([]);
  const [weekSaved, setWeekSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const [hDate, setHDate] = useState("");
  const [hName, setHName] = useState("");
  const [hErrors, setHErrors] = useState<BranchHoursErrorKey[]>([]);
  const [hNote, setHNote] = useState<string | null>(null);

  const setDay = (weekday: number, change: Partial<DayHours>) =>
    setWeek((cur) =>
      cur.map((d) => {
        if (d.weekday !== weekday) return d;
        const next = { ...d, ...change };
        // Opening a closed day fills in the usual times, so one tap is enough.
        if (change.isOpen && !d.isOpen) {
          next.opensAt = d.opensAt || DEFAULT_OPENS;
          next.closesAt = d.closesAt || DEFAULT_CLOSES;
        }
        return next;
      }),
    );

  const submitWeek = async () => {
    setWeekSaved(false);
    const problems = weekProblems(week);
    if (problems.length) {
      setWeekErrors(problems);
      return;
    }
    setBusy(true);
    setWeekErrors([]);
    const r = await keyedAnswer(saveWeek, "BranchHoursPanel.saveWeek")({ branchId, days: week });
    setBusy(false);
    if (!r.ok) {
      setWeekErrors(r.errors);
      return;
    }
    setWeekSaved(true);
    router.refresh();
  };

  const submitHoliday = async () => {
    setHNote(null);
    setBusy(true);
    setHErrors([]);
    const r = await keyedAnswer(
      addHoliday,
      "BranchHoursPanel.addHoliday",
    )({ branchId, on: hDate, name: hName });
    setBusy(false);
    if (!r.ok) {
      setHErrors(r.errors);
      return;
    }
    setHDate("");
    setHName("");
    setHNote(t("branchHours.holidays.added"));
    router.refresh();
  };

  const remove = async (h: Holiday) => {
    setHNote(null);
    setBusy(true);
    setHErrors([]);
    const r = await keyedAnswer(
      removeHoliday,
      "BranchHoursPanel.removeHoliday",
    )({ branchId, holidayId: h.id });
    setBusy(false);
    if (!r.ok) {
      setHErrors(r.errors);
      return;
    }
    setHNote(t("branchHours.holidays.removed"));
    router.refresh();
  };

  return (
    <>
      <form
        className="bh-panel"
        aria-labelledby="bh-week-title"
        onSubmit={(e) => {
          e.preventDefault();
          void submitWeek();
        }}
      >
        <h2 className="bh-panel__title" id="bh-week-title">
          {t("branchHours.title")}
        </h2>
        <p className="bh-muted">{t("branchHours.hint")}</p>
        <ul className="bh-week">
          {week.map((d) => {
            const day = t(`branchHours.weekdays.${d.weekday}`);
            return (
              <li key={d.weekday} className="bh-day">
                <div className="bh-day__head">
                  <span className="bh-day__name" id={`bh-day-${d.weekday}`}>
                    {day}
                  </span>
                  <Toggle
                    checked={d.isOpen}
                    onChange={(on) => setDay(d.weekday, { isOpen: on })}
                    ariaLabel={`${day}: ${t("branchHours.open")}`}
                  />
                </div>
                {d.isOpen ? (
                  <div className="bh-day__times">
                    <Field label={t("branchHours.opensAt")}>
                      <Input
                        type="time"
                        value={d.opensAt}
                        aria-describedby={`bh-day-${d.weekday}`}
                        onChange={(e) => setDay(d.weekday, { opensAt: e.target.value })}
                      />
                    </Field>
                    <Field label={t("branchHours.closesAt")}>
                      <Input
                        type="time"
                        value={d.closesAt}
                        aria-describedby={`bh-day-${d.weekday}`}
                        onChange={(e) => setDay(d.weekday, { closesAt: e.target.value })}
                      />
                    </Field>
                  </div>
                ) : (
                  <span className="bh-day__closed">{t("branchHours.closed")}</span>
                )}
              </li>
            );
          })}
        </ul>
        <Errors errors={weekErrors} />
        <div className="bh-buttons">
          <ActionButton busy={busy} done={weekSaved} variant="primary" type="submit">
            {t("branchHours.saveWeek")}
          </ActionButton>
        </div>
      </form>

      <section className="bh-panel" aria-labelledby="bh-holidays-title">
        <h2 className="bh-panel__title" id="bh-holidays-title">
          {t("branchHours.holidays.title")}
        </h2>
        <p className="bh-muted">{t("branchHours.holidays.hint")}</p>
        {holidays.length === 0 ? (
          <p className="bh-muted">{t("branchHours.holidays.none")}</p>
        ) : (
          <ul className="bh-holidays">
            {holidays.map((h) => (
              <li key={`${h.id}-${h.on}`} className="bh-holiday">
                <span className="bh-holiday__text">
                  <span className="bh-holiday__date">{formats.day(h.on)}</span>
                  <span>
                    {h.name}{" "}
                    {h.branchId === null ? <Badge>{t("branchHours.company.whole")}</Badge> : null}
                  </span>
                </span>
                {h.branchId === null ? null : (
                  <ActionButton
                    actsAtOnce
                    busyLabel={t("core.feel.working")}
                    doneLabel={false}
                    variant="secondary"
                    type="button"
                    disabled={busy}
                    title={t("branchHours.holidays.removeLabel", {
                      name: h.name,
                      date: formats.day(h.on),
                    })}
                    onAction={() => remove(h)}
                  >
                    {t("branchHours.holidays.remove")}
                  </ActionButton>
                )}
              </li>
            ))}
          </ul>
        )}
        <form
          className="bh-add"
          onSubmit={(e) => {
            e.preventDefault();
            void submitHoliday();
          }}
        >
          <Field label={t("branchHours.holidays.date")} required>
            <Input
              type="date"
              min={today}
              max={lastHolidayDay}
              value={hDate}
              onChange={(e) => setHDate(e.target.value)}
            />
          </Field>
          <Field label={t("branchHours.holidays.name")} required>
            <Input value={hName} maxLength={80} onChange={(e) => setHName(e.target.value)} />
          </Field>
          <ActionButton busy={busy} doneLabel={false} variant="secondary" type="submit">
            {t("branchHours.holidays.add")}
          </ActionButton>
        </form>
        <Errors errors={hErrors} />
        {hNote ? (
          <p className="bh-note" role="status">
            {hNote}
          </p>
        ) : null}
      </section>
    </>
  );
}

/** The first entry note when the requested day is a closed day (warns, never blocks). */
export function ClosedDayNote({
  reason,
  isoDate,
}: {
  reason: { kind: "holiday"; name: string } | { kind: "weekday" } | null;
  isoDate: string;
}) {
  if (!reason) return null;
  const weekday = new Date(`${isoDate}T12:00:00Z`).getUTCDay();
  const day = t(`branchHours.weekdays.${weekday === 0 ? 7 : weekday}`);
  return (
    <p className="bh-closed-warning" role="status">
      {reason.kind === "holiday"
        ? t("branchHours.entryWarning.holiday", { name: reason.name })
        : t("branchHours.entryWarning.weekday", { day })}
    </p>
  );
}
