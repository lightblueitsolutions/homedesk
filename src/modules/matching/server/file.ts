import { t } from "@/core/i18n";
import { withWords, type CompanyWords } from "@/core/i18n/words";
import type { Formats } from "@/core/regional/bound";
import type { Cell, FileDocument, FileSection, ValueType } from "@/modules/reports/files/document";
import { fileWords } from "@/modules/reports/server/document";
import { countOf, RESULT_KINDS, type ResultKind, type ResultRow, type Upload } from "../model";
import { differenceBetween, differenceOf, linesText, noteText } from "../texts";

// A saved result as the document the reports' three file writers take (DL-6003). No database here.

export const FILE_PIECE = 1000;
const LINES_IN_FILE = 50;

export type ReadPiece = (kind: ResultKind, piece: number) => Promise<ResultRow[]>;

interface Column {
  key: string;
  type: ValueType;
  cell: (r: ResultRow) => Cell;
  total?: (u: Upload) => Cell;
}

export function resultDocument(
  u: Upload,
  read: ReadPiece,
  f: Formats,
  from: { company: string; by: string; at: string; words: CompanyWords },
): FileDocument {
  // Every text with the company's word for a location is made inside withWords.
  return withWords(from.words, () => ({
    company: from.company,
    title: t("matching.file.title"),
    lines: [
      t("reports.file.filter", { label: from.words.branch, values: u.branch_name }),
      t("matching.result.title", { from: f.day(u.compared_from), to: f.day(u.compared_to) }),
      t("matching.file.compared", {
        file: u.file_name,
        when: f.dateTime(u.created_at),
        who: u.made_by,
      }),
      ...(u.outside_count
        ? [t("matching.result.outside", { count: f.count(u.outside_count) })]
        : []),
      ...(u.withdrawn_count
        ? [t("matching.result.withdrawn", { count: f.count(u.withdrawn_count) })]
        : []),
      t("reports.file.made", { time: f.dateTime(from.at), name: from.by }),
    ],
    note: t("matching.result.frozen"),
    sections: [
      summary(u),
      ...RESULT_KINDS.filter((k) => countOf(u, k) > 0).map((k) =>
        section(u, k, read, f, from.words),
      ),
    ],
    words: fileWords(f),
  }));
}

function summary(u: Upload): FileSection {
  const money: Record<ResultKind, [Cell, Cell]> = {
    matched: [u.matched_total, u.matched_total],
    amount_differs: [u.differs_billing_total, u.differs_homedesk_total],
    billing_only: [u.billing_only_total, null],
    homedesk_only: [null, u.homedesk_only_total],
    duplicate: [u.duplicate_total, null],
    unreadable: [null, null],
  };
  return {
    heading: t("matching.file.summary"),
    columns: [
      { label: t("matching.file.result"), type: "text" },
      { label: t("matching.file.count"), type: "int" },
      { label: t("matching.result.columns.billing"), type: "money" },
      { label: t("matching.result.columns.homedesk"), type: "money" },
    ],
    rows: [RESULT_KINDS.map((k) => [t(`matching.result.kinds.${k}`), countOf(u, k), ...money[k]])],
    totals: null,
    count: RESULT_KINDS.length,
  };
}

function columnsOf(kind: ResultKind, f: Formats): Column[] {
  const number: Column = { key: "number", type: "text", cell: (r) => r.invoice_number };
  const written: Column = { key: "written", type: "text", cell: (r) => r.homedesk_number };
  const date: Column = { key: "date", type: "date", cell: (r) => r.billing_on };
  const billing: Column = {
    key: "billing",
    type: "money",
    cell: (r) => r.billing_amount,
    total: (u) =>
      ({
        matched: u.matched_total,
        amount_differs: u.differs_billing_total,
        billing_only: u.billing_only_total,
        homedesk_only: null,
        duplicate: u.duplicate_total,
        unreadable: null,
      })[kind],
  };
  const homedesk: Column = {
    key: "homedesk",
    type: "money",
    cell: (r) => r.homedesk_amount,
    total: (u) =>
      kind === "amount_differs"
        ? u.differs_homedesk_total
        : kind === "homedesk_only"
          ? u.homedesk_only_total
          : null,
  };
  const difference: Column = {
    key: "difference",
    type: "money",
    cell: differenceOf,
    total: (u) => differenceBetween(u.differs_billing_total, u.differs_homedesk_total),
  };
  const order: Column = {
    key: "order",
    type: "text",
    cell: (r) =>
      r.orders
        .map((o) => (o.cancelled ? `${o.number} (${t("matching.result.cancelled")})` : o.number))
        .join(", "),
  };
  const lines: Column = {
    key: "lines",
    type: "text",
    cell: (r) => linesText(r, LINES_IN_FILE, f),
  };
  const note: Column = { key: "note", type: "text", cell: (r) => noteText(r, f) };
  const all: Record<ResultKind, Column[]> = {
    matched: [number, written, date, billing, order],
    amount_differs: [number, written, date, billing, homedesk, difference, order],
    billing_only: [number, date, billing, lines, note],
    homedesk_only: [number, homedesk, order],
    duplicate: [number, billing, homedesk, lines, note, order],
    unreadable: [number, billing, date, lines, note],
  };
  return all[kind];
}

function section(
  u: Upload,
  kind: ResultKind,
  read: ReadPiece,
  f: Formats,
  words: CompanyWords,
): FileSection {
  const columns = columnsOf(kind, f);
  const count = countOf(u, kind);
  const totals = columns.map((c) => c.total?.(u) ?? null);
  async function* rows() {
    let given = 0;
    for (let piece = 0; given < count; piece++) {
      const next = await read(kind, piece);
      // A file with lines missing is worse than no file.
      if (next.length === 0 || given + next.length > count) throw new Error("rows_missing");
      if (given + next.length < count && next.length < FILE_PIECE) throw new Error("rows_missing");
      given += next.length;
      yield withWords(words, () => next.map((r) => columns.map((c) => c.cell(r))));
    }
  }
  return {
    heading: t(`matching.result.kinds.${kind}`),
    columns: columns.map((c) => ({ label: t(`matching.result.columns.${c.key}`), type: c.type })),
    rows: rows(),
    totals: totals.some((v) => v !== null) ? totals : null,
    count,
  };
}
