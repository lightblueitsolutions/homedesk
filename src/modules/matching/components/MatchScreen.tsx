"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Button, Card, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { readTable, TableError, type Table } from "@/core/files/table";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { bindFormats } from "@/core/regional/bound";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import {
  columnLabels,
  findHeader,
  guessColumns,
  HEADER_LINES,
  type ColumnLabel,
  type Columns,
} from "../lib/columns";
import { linesToSend, MAX_FILE_MB, MAX_LINES, packLines } from "../lib/lines";
import {
  outsideCount,
  readTotal,
  suggestPeriod,
  type MatchInput,
  type MatchingResult,
  type Place,
} from "../model";

const PREVIEW_LINES = 5;
const NONE: Columns = { number: -1, amount: -1, date: -1 };

/** What a file was read as, and what the person chose for it. */
interface Chosen {
  fileName: string;
  table: Table;
  sheet: number;
  header: number;
  columns: Columns;
  /** null until the person changes the dates: then the file's own dates are used. */
  period: { from: string; to: string } | null;
}

/**
 * Bill matching, the file (Phase 2 section 11.4). The file is read here, in the browser, and is
 * never sent or kept: the person checks the columns and sees the first lines the way HomeDesk
 * reads them, and only the number, amount and date of each line go to the server.
 */
export function MatchScreen({
  places,
  today,
  submit,
}: {
  places: Place[];
  /** Today at the company ("2026-05-02"). */
  today: string;
  submit: WithKey<(input: MatchInput) => Promise<MatchingResult<{ id: string }>>>;
}) {
  const router = useRouter();
  const company = useFormats();
  const [placeId, setPlaceId] = useState(places[0]?.id ?? "");
  const [chosen, setChosen] = useState<Chosen | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [reading, setReading] = useState(false);
  const [busy, setBusy] = useState(false);
  // A file picked before the screen's buttons came alive is read as soon as it is ready (DL-2830).
  const earlyFileRead = useRef(false);

  // The two steps replace each other: whoever does not see that is taken to the new one.
  const step = useRef<HTMLDivElement>(null);
  const isChosen = chosen !== null;
  const wasChosen = useRef(isChosen);
  useEffect(() => {
    if (wasChosen.current !== isChosen) step.current?.focus();
    wasChosen.current = isChosen;
  }, [isChosen]);

  const place = places.find((p) => p.id === placeId) ?? places[0];
  const formats = useMemo(
    () => (place?.settings ? bindFormats(place.settings) : company),
    [place, company],
  );

  const start = (fileName: string, table: Table, sheet: number): Chosen => {
    const rows = table.sheets[sheet]!.rows;
    const last = place?.columns ?? null;
    const header = findHeader(rows, last);
    const columns = guessColumns(columnLabels(rows, header), last);
    return { fileName, table, sheet, header, columns, period: null };
  };

  const readFile = async (f: File) => {
    setProblem(null);
    if (f.size > MAX_FILE_MB * 1024 * 1024)
      return setProblem(t("matching.problems.tooLarge", { mb: String(MAX_FILE_MB) }));
    setReading(true);
    try {
      const table = await readTable(f);
      setChosen(start(f.name, table, 0));
    } catch (e) {
      setProblem(t(`matching.problems.${e instanceof TableError ? e.code : "broken"}`));
    }
    setReading(false);
  };

  const rows = chosen ? chosen.table.sheets[chosen.sheet]!.rows : null;
  const csv = chosen?.table.from === "csv";
  const header = chosen?.header ?? -1;
  const columns = chosen?.columns ?? NONE;
  const labels = useMemo(() => (rows ? columnLabels(rows, header) : []), [rows, header]);
  const sent = useMemo(
    () => (rows ? linesToSend(rows, header, columns, formats.settings, csv) : null),
    [rows, header, columns, formats, csv],
  );

  if (!chosen || !rows || !sent)
    return (
      <div
        ref={step}
        tabIndex={-1}
        role="group"
        aria-label={t("matching.upload.title")}
        className="match-step"
      >
        <Card title={t("matching.upload.title")}>
          <div className="match-form">
            {places.length > 1 ? (
              <Field label={t("matching.upload.place")} required>
                <Select
                  value={placeId}
                  onChange={(e) => setPlaceId(e.target.value)}
                  options={places.map((p) => ({
                    value: p.id,
                    label: p.is_active
                      ? p.name
                      : t("matching.upload.closedPlace", { name: p.name }),
                  }))}
                />
              </Field>
            ) : null}
            <Field
              label={t("matching.upload.file")}
              hint={t("matching.upload.help", {
                mb: String(MAX_FILE_MB),
                lines: company.count(MAX_LINES),
              })}
            >
              <input
                className="match-file"
                type="file"
                accept=".csv,.txt,.xlsx,.xls,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                ref={(el) => {
                  const f = el?.files?.[0];
                  if (el && f && !earlyFileRead.current) {
                    earlyFileRead.current = true;
                    el.value = "";
                    void readFile(f);
                  }
                }}
                disabled={reading}
                onChange={(e) => {
                  earlyFileRead.current = true;
                  const f = e.target.files?.[0];
                  // The same file, repaired, can be chosen again.
                  e.target.value = "";
                  if (f) void readFile(f);
                }}
              />
            </Field>
          </div>
          {reading ? (
            <p className="match-muted" role="status">
              {t("matching.upload.reading")}
            </p>
          ) : null}
          {problem ? (
            <p className="match-error" role="alert">
              {problem}
            </p>
          ) : null}
          <p className="match-muted">{t("matching.upload.privacy")}</p>
        </Card>
      </div>
    );

  const change = (next: Partial<Chosen>) => {
    setProblem(null);
    setChosen({ ...chosen, ...next });
  };
  const setHeader = (next: number) => {
    const names = columnLabels(rows, next);
    change({ header: next, columns: guessColumns(names, place?.columns ?? null) });
  };
  const nameOf = (l: ColumnLabel) =>
    l.name === null
      ? t("matching.map.column", { letter: l.letter })
      : l.value === l.name
        ? l.name
        : t("matching.map.namedColumn", { name: l.name, letter: l.letter });
  const options = labels.map((l, i) => ({ value: String(i), label: nameOf(l) }));

  const { number, amount, date } = columns;
  const period = chosen.period ?? suggestPeriod(sent.lines, today);
  const same = number >= 0 && (number === amount || number === date);
  const sameColumn = same || (amount >= 0 && amount === date);
  const last = place?.columns;
  const remembered =
    !!last && labels[number]?.value === last.number && labels[amount]?.value === last.amount;
  const outside = outsideCount(sent.lines, period.from, period.to);
  const stop =
    number < 0 || amount < 0
      ? t("matching.problems.needColumns")
      : sameColumn
        ? t("matching.problems.sameColumn")
        : sent.tooMany === "lines"
          ? t("matching.problems.lines", {
              count: company.count(sent.lines.length),
              max: company.count(MAX_LINES),
            })
          : sent.tooMany === "size"
            ? t("matching.problems.size")
            : null;

  const run = async () => {
    setProblem(null);
    setBusy(true);
    try {
      const r = await keyedAnswer(
        submit,
        "MatchScreen.submit",
      )({
        branchId: placeId,
        from: period.from,
        to: period.to,
        fileName: chosen.fileName,
        columns: {
          number: labels[number]!.value,
          amount: labels[amount]!.value,
          ...(date >= 0 ? { date: labels[date]!.value } : {}),
        },
        lines: packLines(sent.lines),
      });
      if (r.ok) return router.push(`/money/matching/${r.data.id}`);
      setProblem(t(`matching.errors.${r.error}`));
    } catch {
      setProblem(t("matching.errors.failed"));
    }
    setBusy(false);
  };

  const byLine = new Map(rows.map((r) => [r.line, r]));
  const preview = sent.lines.slice(0, PREVIEW_LINES).map((l) => {
    const cells = byLine.get(l[0])?.cells ?? [];
    const unread = (i: number) => {
      const text = cells[i]?.text.trim();
      return (
        <span className="match-error">
          {text ? t("matching.map.unread", { text }) : t("matching.map.blank")}
        </span>
      );
    };
    return {
      line: l[0],
      number: l[1] || unread(number),
      amount: l[2] ? formats.money(l[2]) : unread(amount),
      date: l[3] ? formats.day(l[3]) : unread(date),
      dateRead: Boolean(l[3]),
    };
  });
  const usual = formats.settings;
  const commaFormat = usual.numberFormat === "dot_comma" || usual.numberFormat === "space_comma";
  const notes: string[] = [];
  if (sent.otherWay.date)
    notes.push(
      t(usual.dateFormat === "MM/DD/YYYY" ? "matching.map.dayFirst" : "matching.map.monthFirst"),
    );
  if (sent.otherWay.amount)
    notes.push(t(commaFormat ? "matching.map.dotDecimal" : "matching.map.commaDecimal"));
  const unreadLines = sent.lines.filter((l) => l[2] === "" || l[3] === "").length;

  return (
    <div
      ref={step}
      tabIndex={-1}
      role="group"
      aria-label={t("matching.map.title")}
      className="match-step"
    >
      <Card
        title={t("matching.map.title")}
        subtitle={[places.length > 1 ? place?.name : null, chosen.fileName]
          .filter(Boolean)
          .join(" · ")}
        actions={
          <Button variant="secondary" size="sm" disabled={busy} onClick={() => setChosen(null)}>
            {t("matching.upload.other")}
          </Button>
        }
      >
        {remembered ? <p className="match-muted">{t("matching.map.remembered")}</p> : null}
        {chosen.table.brokenQuote ? (
          <p className="match-warning">{t("matching.problems.brokenQuote")}</p>
        ) : null}
        <div className="match-form">
          {chosen.table.sheets.length > 1 ? (
            <Field label={t("matching.map.sheet")}>
              <Select
                value={String(chosen.sheet)}
                onChange={(e) =>
                  change(start(chosen.fileName, chosen.table, Number(e.target.value)))
                }
                options={chosen.table.sheets.map((s, i) => ({ value: String(i), label: s.name }))}
              />
            </Field>
          ) : null}
          <Field label={t("matching.map.header")}>
            <Select
              value={String(header)}
              onChange={(e) => setHeader(Number(e.target.value))}
              options={[
                ...rows.slice(0, HEADER_LINES).map((r, i) => ({
                  value: String(i),
                  label: t("matching.map.headerLine", {
                    line: r.line,
                    text: shorten(
                      r.cells
                        .map((c) => c.text.trim())
                        .filter(Boolean)
                        .join(", "),
                    ),
                  }),
                })),
                { value: "-1", label: t("matching.map.noHeader") },
              ]}
            />
          </Field>
          <Field label={t("matching.map.number")} required>
            <Select
              value={String(number)}
              onChange={(e) => change({ columns: { ...columns, number: Number(e.target.value) } })}
              options={[{ value: "-1", label: t("matching.map.choose") }, ...options]}
            />
          </Field>
          <Field label={t("matching.map.amount")} required>
            <Select
              value={String(amount)}
              onChange={(e) => change({ columns: { ...columns, amount: Number(e.target.value) } })}
              options={[{ value: "-1", label: t("matching.map.choose") }, ...options]}
            />
          </Field>
          <Field label={t("matching.map.date")}>
            <Select
              value={String(date)}
              onChange={(e) => change({ columns: { ...columns, date: Number(e.target.value) } })}
              options={[{ value: "-1", label: t("matching.map.noDate") }, ...options]}
            />
          </Field>
        </div>

        {stop ? (
          <p className="match-error" role="status">
            {stop}
          </p>
        ) : (
          <>
            <section className="match-preview">
              <h3 className="match-h3">{t("matching.map.preview")}</h3>
              <table className="match-table match-table--small">
                <thead>
                  <tr>
                    <th scope="col">{t("matching.map.line")}</th>
                    <th scope="col">{t("matching.map.number")}</th>
                    {date >= 0 ? <th scope="col">{t("matching.result.columns.date")}</th> : null}
                    <th scope="col" className="match-num">
                      {t("matching.map.amount")}
                    </th>
                  </tr>
                </thead>
                <tbody>
                  {preview.map((p) => (
                    <tr key={p.line}>
                      <td className="match-short">{p.line}</td>
                      <td>{p.number}</td>
                      {date >= 0 ? (
                        <td className={p.dateRead ? "match-short" : undefined}>{p.date}</td>
                      ) : null}
                      <td className="match-num">{p.amount}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
              <p className="match-strong">
                {t("matching.map.facts", {
                  count: company.count(sent.lines.length),
                  total: formats.money(readTotal(sent.lines)),
                })}
              </p>
              <p className="match-muted">{t("matching.map.factsHelp")}</p>
              {notes.map((n) => (
                <p key={n} className="match-warning">
                  {n}
                </p>
              ))}
              {unreadLines ? (
                <p className="match-warning">
                  {t("matching.map.unreadLines", { count: company.count(unreadLines) })}
                </p>
              ) : null}
              {sent.moved ? (
                <p className="match-warning">
                  {t("matching.map.moved", { count: company.count(sent.moved) })}
                </p>
              ) : null}
              {sent.turned ? <p className="match-warning">{t("matching.map.turned")}</p> : null}
              {sent.empty ? (
                <p className="match-muted">
                  {t("matching.map.emptyLines", { count: company.count(sent.empty) })}
                </p>
              ) : null}
            </section>

            <div className="match-form">
              <Field label={t("matching.period.from")} required>
                <Input
                  type="date"
                  value={period.from}
                  onChange={(e) => change({ period: { ...period, from: e.target.value } })}
                />
              </Field>
              <Field label={t("matching.period.to")} required>
                <Input
                  type="date"
                  value={period.to}
                  onChange={(e) => change({ period: { ...period, to: e.target.value } })}
                />
              </Field>
            </div>
            <p className="match-muted">
              {t(date >= 0 ? "matching.period.help" : "matching.period.noDate")}
            </p>
            {outside && period.from && period.to ? (
              <p className="match-warning">
                {t("matching.period.outside", { count: company.count(outside) })}
              </p>
            ) : null}
          </>
        )}
        {problem ? (
          <p className="match-error" role="alert">
            {problem}
          </p>
        ) : null}
        <div className="match-actions">
          <ActionButton
            variant="primary"
            onAction={run}
            busy={busy}
            busyLabel={t("matching.running")}
            doneLabel={false}
            disabled={stop !== null || !period.from || !period.to}
          >
            {t("matching.run")}
          </ActionButton>
        </div>
      </Card>
    </div>
  );
}

const shorten = (s: string) => (s.length > 60 ? `${s.slice(0, 57)}…` : s);
