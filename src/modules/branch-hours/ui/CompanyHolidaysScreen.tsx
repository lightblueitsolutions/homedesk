"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Input, PageHeader, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import type { DateFormat } from "@/core/regional/formats";
import { Field } from "@/modules/customers/components/Field";
import {
  draftProblems,
  holidaysBetween,
  readHolidayFile,
  repeatInYear,
  type HolidayDraft,
  type HolidayRow,
  MAX_HOLIDAYS_AT_ONCE,
} from "../holidays";
import type { BranchHoursErrorKey, BranchHoursResult, Holiday } from "../model";
import "./branch-hours.css";

const HERE = "/settings/holidays";
const EMPTY: HolidayDraft = { on: "", name: "", isYearly: false };
type Draft = HolidayDraft & { key: number };

/**
 * The holidays of the whole company, a year at a time (standard 8.11, DL-5868). The Owner types
 * them, copies last year's or reads a file: all three fill the same rows, which are saved together
 * after a last look. A day that has passed stays as it was.
 */
export function CompanyHolidaysScreen({
  holidays,
  year,
  today,
  lastDay,
  dateFormat,
  canEdit,
  add,
  remove,
}: {
  holidays: HolidayRow[];
  year: number;
  today: string;
  lastDay: string;
  dateFormat: DateFormat;
  canEdit: boolean;
  add: WithKey<
    (rows: HolidayDraft[]) => Promise<BranchHoursResult<{ added: number; booked: number }>>
  >;
  remove: WithKey<
    (input: { holidayId: string }) => Promise<BranchHoursResult<{ holiday_id: string }>>
  >;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [drafts, setDrafts] = useState<Draft[]>([{ ...EMPTY, key: 0 }]);
  const [nextKey, setNextKey] = useState(1);
  const [problems, setProblems] = useState<Record<number, BranchHoursErrorKey>>({});
  const [refusal, setRefusal] = useState<BranchHoursErrorKey[]>([]);
  const [listErrors, setListErrors] = useState<BranchHoursErrorKey[]>([]);
  const [note, setNote] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const shown = holidaysBetween(holidays, `${year}-01-01`, `${year}-12-31`);
  const taken = new Set(holidaysBetween(holidays, today, lastDay).map((h) => h.on));
  const thisYear = Number(today.slice(0, 4));

  const clear = () => {
    setProblems({});
    setRefusal([]);
    setNote(null);
  };
  /** Rows from last year or a file go behind what is typed already; an empty row makes way. */
  const room = MAX_HOLIDAYS_AT_ONCE - drafts.filter((d) => d.on || d.name.trim()).length;
  const fill = (rows: HolidayDraft[]) => {
    setDrafts((cur) => [
      ...cur.filter((d) => d.on || d.name.trim()),
      ...rows.map((r, i) => ({ ...r, key: nextKey + i })),
    ]);
    setNextKey((n) => n + rows.length);
  };
  const change = (key: number, next: Partial<HolidayDraft>) => {
    clear();
    setDrafts((cur) => cur.map((d) => (d.key === key ? { ...d, ...next } : d)));
  };
  const takeOut = (key: number) => {
    clear();
    setDrafts((cur) =>
      cur.length > 1 ? cur.filter((d) => d.key !== key) : [{ ...EMPTY, key: nextKey }],
    );
    setNextKey((n) => n + 1);
  };

  const copy = () => {
    clear();
    const have = new Set([...taken, ...drafts.map((d) => d.on)]);
    const rows = repeatInYear(holidays, year, today, have);
    if (!rows.length) return setNote(t("branchHours.company.nothingToCopy", { year: year - 1 }));
    fill(rows);
    setNote(t("branchHours.company.copied", { n: rows.length }));
  };
  const readFile = async (file: File) => {
    clear();
    const { rows, wrong } = readHolidayFile(await file.text(), dateFormat);
    const taking = rows.slice(0, Math.max(room, 0));
    if (taking.length) fill(taking);
    setNote(
      [
        t("branchHours.company.fromFile", { n: taking.length }),
        taking.length < rows.length
          ? t("branchHours.company.tooMany", { n: MAX_HOLIDAYS_AT_ONCE })
          : "",
        wrong.length ? t("branchHours.company.leftOut", { lines: wrong.join(", ") }) : "",
      ]
        .filter(Boolean)
        .join(" "),
    );
  };

  const submit = async () => {
    clear();
    const found = draftProblems(drafts, { today, last: lastDay, taken });
    if (found.some(Boolean)) {
      setProblems(
        Object.fromEntries(
          drafts.flatMap((d, i) => (found[i] ? [[d.key, found[i]]] : [])),
        ) as Record<number, BranchHoursErrorKey>,
      );
      return;
    }
    setBusy(true);
    const r = await keyedAnswer(
      add,
      "CompanyHolidaysScreen.add",
    )(drafts.map(({ on, name, isYearly }) => ({ on, name: name.trim(), isYearly })));
    setBusy(false);
    if (!r.ok) return setRefusal(r.errors);
    // What was typed while the save was running stays.
    setDrafts((cur) => {
      const left = cur.filter((d) => !drafts.includes(d));
      return left.length ? left : [{ ...EMPTY, key: nextKey }];
    });
    setNextKey((n) => n + 1);
    setNote(
      [
        t("branchHours.company.added", { n: r.data.added }),
        r.data.booked ? t("branchHours.company.booked", { n: r.data.booked }) : "",
      ]
        .filter(Boolean)
        .join(" "),
    );
    router.refresh();
  };
  const takeAway = async (h: Holiday) => {
    clear();
    setListErrors([]);
    setBusy(true);
    const r = await keyedAnswer(remove, "CompanyHolidaysScreen.remove")({ holidayId: h.id });
    setBusy(false);
    if (!r.ok) return setListErrors(r.errors);
    router.refresh();
  };

  return (
    <div className="app-stack">
      <PageHeader title={t("branchHours.company.title")} breadcrumbs={[t("settings.nav.group")]} />
      <section className="bh-panel" aria-labelledby="bh-company-title">
        <h2 className="bh-panel__title" id="bh-company-title">
          {t("branchHours.company.inYear", { year })}
        </h2>
        <p className="bh-muted">{t("branchHours.company.hint")}</p>
        <nav className="bh-buttons" aria-label={t("branchHours.company.years")}>
          {[thisYear - 1, thisYear, thisYear + 1, thisYear + 2].map((y) => (
            <Link
              key={y}
              href={`${HERE}?year=${y}`}
              aria-current={y === year ? "page" : undefined}
              className={`hd-btn hd-btn--sm hd-focusable ${y === year ? "hd-btn--primary" : "hd-btn--secondary"}`}
            >
              {y}
            </Link>
          ))}
        </nav>
        {shown.length === 0 ? (
          <p className="bh-muted">{t("branchHours.company.none", { year })}</p>
        ) : (
          <ul className="bh-holidays" aria-labelledby="bh-company-title">
            {shown.map((h) => (
              <li key={`${h.id}-${h.on}`} className="bh-holiday">
                <span className="bh-holiday__text">
                  <span className="bh-holiday__date">{formats.day(h.on)}</span>
                  <span>
                    {h.name}{" "}
                    {h.isYearly ? <Badge>{t("branchHours.company.everyYear")}</Badge> : null}
                  </span>
                </span>
                {canEdit && h.on >= today ? (
                  <ActionButton
                    actsAtOnce
                    busyLabel={t("core.feel.working")}
                    doneLabel={false}
                    variant="secondary"
                    type="button"
                    disabled={busy}
                    aria-label={t("branchHours.holidays.removeLabel", {
                      name: h.name,
                      date: formats.day(h.on),
                    })}
                    onAction={() => takeAway(h)}
                  >
                    {t(
                      h.isYearly ? "branchHours.company.endYearly" : "branchHours.holidays.remove",
                    )}
                  </ActionButton>
                ) : null}
              </li>
            ))}
          </ul>
        )}
        {listErrors.length ? (
          <div className="bh-errors" role="alert">
            {listErrors.map((e) => (
              <p key={e}>{t(`branchHours.errors.${e}`)}</p>
            ))}
          </div>
        ) : null}
      </section>

      {canEdit ? (
        <form
          className="bh-panel"
          aria-labelledby="bh-company-add"
          onSubmit={(e) => {
            e.preventDefault();
            void submit();
          }}
        >
          <h2 className="bh-panel__title" id="bh-company-add">
            {t("branchHours.company.addTitle")}
          </h2>
          <p className="bh-muted">{t("branchHours.company.addHint")}</p>
          <div className="bh-buttons">
            <ActionButton
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              variant="secondary"
              type="button"
              onAction={copy}
            >
              {t("branchHours.company.copy", { year: year - 1 })}
            </ActionButton>
          </div>
          <Field
            label={t("branchHours.company.file")}
            hint={t("branchHours.company.fileHint", { format: dateFormat })}
          >
            <input
              className="bh-file"
              type="file"
              accept=".csv,text/csv"
              onChange={(e) => {
                const f = e.target.files?.[0];
                if (f) void readFile(f);
                // The same file can be chosen again after it was changed.
                e.target.value = "";
              }}
            />
          </Field>
          <ul className="bh-drafts">
            {drafts.map((d) => (
              <li key={d.key} className="bh-draft">
                <Field label={t("branchHours.holidays.date")} required>
                  <Input
                    type="date"
                    min={today}
                    max={lastDay}
                    value={d.on}
                    onChange={(e) => change(d.key, { on: e.target.value })}
                  />
                </Field>
                <Field label={t("branchHours.holidays.name")} required>
                  <Input
                    value={d.name}
                    maxLength={80}
                    onChange={(e) => change(d.key, { name: e.target.value })}
                  />
                </Field>
                <Toggle
                  label={t("branchHours.company.everyYear")}
                  checked={d.isYearly}
                  onChange={(isYearly) => change(d.key, { isYearly })}
                />
                <ActionButton
                  busyLabel={t("core.feel.working")}
                  doneLabel={false}
                  variant="ghost"
                  type="button"
                  aria-label={t("branchHours.company.takeOutLabel", {
                    name: d.name.trim() || t("branchHours.company.emptyRow"),
                  })}
                  onAction={() => takeOut(d.key)}
                >
                  {t("branchHours.company.takeOut")}
                </ActionButton>
                {problems[d.key] ? (
                  <p className="bh-errors bh-draft__problem" role="alert">
                    {t(`branchHours.errors.${problems[d.key]}`)}
                  </p>
                ) : null}
              </li>
            ))}
          </ul>
          {refusal.length ? (
            <div className="bh-errors" role="alert">
              {refusal.map((e) => (
                <p key={e}>{t(`branchHours.errors.${e}`)}</p>
              ))}
            </div>
          ) : null}
          {note ? (
            <p className="bh-note" role="status">
              {note}
            </p>
          ) : null}
          <div className="bh-buttons">
            <ActionButton
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              variant="secondary"
              type="button"
              onAction={() => fill([EMPTY])}
            >
              {t("branchHours.company.another")}
            </ActionButton>
            <ActionButton busy={busy} doneLabel={false} variant="primary" type="submit">
              {t("branchHours.company.save")}
            </ActionButton>
          </div>
        </form>
      ) : (
        <p className="bh-muted">{t("branchHours.company.ownerOnly")}</p>
      )}
    </div>
  );
}
