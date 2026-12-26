import Link from "next/link";
import type { ReactNode } from "react";
import { Card, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import {
  countOf,
  openCount,
  RESULT_KINDS,
  ROWS_PAGE,
  type ResultKind,
  type ResultRow,
  type Upload,
} from "../model";
import { Pages } from "./Pages";

const LINES_SHOWN = 10;

/**
 * One saved comparison: how many bills and how much money each kind of result holds, and the lines of
 * one kind at a time. Every line opens its order, where a wrong bill is corrected; this page itself
 * changes nothing.
 */
export function ResultScreen({
  upload: u,
  kind,
  rows,
  page,
  formats: f,
}: {
  upload: Upload;
  kind: ResultKind;
  rows: ResultRow[];
  page: number;
  formats: Formats;
}) {
  const address = `/money/matching/${u.id}`;
  const totals: Record<ResultKind, ReactNode> = {
    matched: f.money(u.matched_total),
    amount_differs: (
      <>
        <span>{t("matching.result.billing", { amount: f.money(u.differs_billing_total) })}</span>{" "}
        <span>{t("matching.result.homedesk", { amount: f.money(u.differs_homedesk_total) })}</span>
      </>
    ),
    billing_only: f.money(u.billing_only_total),
    homedesk_only: f.money(u.homedesk_only_total),
    duplicate: f.money(u.duplicate_total),
    unreadable: null,
  };

  return (
    <div className="app-stack match">
      <PageHeader
        title={t("matching.result.title", {
          from: f.day(u.compared_from),
          to: f.day(u.compared_to),
        })}
        breadcrumbs={[t("matching.breadcrumb"), t("matching.title")]}
        actions={
          <Link className="match-button" href="/money/matching">
            {t("matching.result.new")}
          </Link>
        }
      />
      <div className="match-facts">
        <p className="match-muted">
          {t("matching.result.made", {
            place: u.branch_name,
            file: u.file_name,
            when: f.dateTime(u.created_at),
            who: u.made_by,
          })}
        </p>
        <p className="match-muted">{t("matching.result.frozen")}</p>
        {u.outside_count ? (
          <p className="match-muted">
            {t("matching.result.outside", { count: f.count(u.outside_count) })}
          </p>
        ) : null}
        {u.withdrawn_count ? (
          <p className="match-muted">
            {t("matching.result.withdrawn", { count: f.count(u.withdrawn_count) })}
          </p>
        ) : null}
      </div>
      {openCount(u) === 0 && u.matched_count > 0 ? (
        <p className="match-good" role="status">
          {t("matching.result.allMatch", {
            count: f.count(u.matched_count),
            total: f.money(u.matched_total),
          })}
        </p>
      ) : null}

      <nav className="match-tabs" aria-label={t("matching.result.tabs")}>
        {RESULT_KINDS.map((k) => (
          <Link
            key={k}
            className={`match-tab match-tab--${countOf(u, k) === 0 ? "none" : k === "matched" ? "good" : "look"}`}
            href={`${address}?show=${k}`}
            aria-current={k === kind ? "page" : undefined}
            scroll={false}
          >
            <span className="match-tab__name">{t(`matching.result.kinds.${k}`)}</span>{" "}
            <span className="match-tab__count">{f.count(countOf(u, k))}</span>{" "}
            <span className="match-tab__total">{totals[k]}</span>
          </Link>
        ))}
      </nav>

      <Card
        title={t(`matching.result.kinds.${kind}`)}
        subtitle={t(`matching.result.help.${kind}`)}
        flush
      >
        {rows.length === 0 ? (
          <p className="match-empty">{t("matching.result.none")}</p>
        ) : (
          <Rows kind={kind} rows={rows} formats={f} />
        )}
      </Card>
      <Pages
        page={page}
        size={ROWS_PAGE}
        total={countOf(u, kind)}
        formats={f}
        href={(p) => `${address}?show=${kind}&page=${p}`}
        words={{ back: t("matching.result.back"), next: t("matching.result.next") }}
      />
    </div>
  );
}

interface Column {
  key: string;
  numeric?: boolean;
  cell: (r: ResultRow) => ReactNode;
}

function Rows({
  kind,
  rows,
  formats: f,
}: {
  kind: ResultKind;
  rows: ResultRow[];
  formats: Formats;
}) {
  const money = (v: ResultRow["billing_amount"]) => (v === null ? null : f.money(v));
  const number: Column = {
    key: "number",
    cell: (r) => (
      <>
        <span className="match-strong">{r.invoice_number}</span>
        {r.homedesk_number && r.homedesk_number !== r.invoice_number ? (
          <span className="match-sub">
            {t("matching.result.written", { number: r.homedesk_number })}
          </span>
        ) : null}
      </>
    ),
  };
  const lines: Column = {
    key: "lines",
    cell: (r) => {
      const all = r.file_lines ?? (r.file_row_number ? [r.file_row_number] : []);
      const text = all.slice(0, LINES_SHOWN).join(", ");
      return all.length > LINES_SHOWN
        ? t("matching.result.moreLines", {
            lines: text,
            count: f.count(all.length - LINES_SHOWN),
          })
        : text;
    },
  };
  const date: Column = { key: "date", cell: (r) => f.day(r.billing_on) };
  const billing: Column = { key: "billing", numeric: true, cell: (r) => money(r.billing_amount) };
  const homedesk: Column = {
    key: "homedesk",
    numeric: true,
    cell: (r) => (
      <>
        {money(r.homedesk_amount)}
        {r.orders.length > 1 ? (
          <span className="match-sub">{t("matching.result.sum", { count: r.orders.length })}</span>
        ) : null}
      </>
    ),
  };
  const difference: Column = {
    key: "difference",
    numeric: true,
    cell: (r) => (
      <span className="match-strong">
        {f.money(Number(r.billing_amount ?? 0) - Number(r.homedesk_amount ?? 0))}
      </span>
    ),
  };
  const order: Column = {
    key: "order",
    cell: (r) =>
      r.orders.length ? (
        <ul className="match-orders">
          {r.orders.map((o) => (
            <li key={o.id}>
              <Link className="match-link" href={`/jobs/${o.id}`}>
                {o.number}
              </Link>
              {r.orders.length > 1 ? (
                <span className="match-muted">{f.money(o.amount)}</span>
              ) : null}
              {o.cancelled ? (
                <span className="match-tag">{t("matching.result.cancelled")}</span>
              ) : null}
            </li>
          ))}
        </ul>
      ) : null,
  };
  const note: Column = {
    key: "note",
    cell: (r) =>
      r.problem
        ? t(`matching.result.unread.${r.problem}`)
        : r.hint
          ? t(`matching.result.hints.${r.hint}`, {
              value: (r.hint === "other_date" ? f.day(r.hint_value) : r.hint_value) ?? "",
            })
          : null,
  };
  const columns: Record<ResultKind, Column[]> = {
    matched: [number, date, billing, order],
    amount_differs: [number, date, billing, homedesk, difference, order],
    billing_only: [number, date, billing, lines, note],
    homedesk_only: [number, homedesk, order],
    duplicate: [number, billing, homedesk, lines, note, order],
    unreadable: [number, billing, date, lines, note],
  };

  return (
    <table className="match-table">
      <thead>
        <tr>
          {columns[kind].map((c) => (
            <th key={c.key} scope="col" className={c.numeric ? "match-num" : undefined}>
              {t(`matching.result.columns.${c.key}`)}
            </th>
          ))}
        </tr>
      </thead>
      <tbody>
        {rows.map((r) => (
          <tr key={r.id}>
            {columns[kind].map((c) => (
              <td
                key={c.key}
                data-label={t(`matching.result.columns.${c.key}`)}
                className={c.numeric ? "match-num" : undefined}
              >
                <div>{c.cell(r)}</div>
              </td>
            ))}
          </tr>
        ))}
      </tbody>
    </table>
  );
}
