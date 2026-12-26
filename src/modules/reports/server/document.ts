import { parseStatement, statementSections } from "@/modules/month-statement/model";
import { t } from "@/core/i18n";
import { currentWords, NEUTRAL_WORDS, parseWords, withWords } from "@/core/i18n/words";
import type { Formats } from "@/core/regional/bound";
import {
  kindLabel,
  parseCampaigns,
  parsePoints,
  parseVouchers,
} from "@/modules/campaign-reports/model";
import type { Cell, FileColumn, FileDocument, FileSection, ValueType } from "../files/document";
import {
  columnLabel,
  customerWords,
  periodText,
  reportAbout,
  reportTitle,
  toCell,
  totalCells,
  valueType,
  type FileFormat,
  type Raw,
  type ReportColumn,
  type Words,
} from "../model";

// From what the database read for a file to the document the three writers take. No database here.

/** The answer of report_file_start: what goes on top, and how many pieces of rows follow. */
export interface FileStart {
  id: string;
  tenant_id: string;
  key: string;
  format: FileFormat;
  as_of: string;
  own_name: string | null;
  base?: string | null;
  company: string;
  asked_by: string | null;
  date_kind: "range" | "day" | "now";
  settings: Record<string, string | null>;
  filters: {
    from?: string;
    to?: string;
    type_label?: string;
    branches?: string[];
    workspaces?: string[];
    stages?: string[];
    modes?: string[];
    staff?: string;
  };
  customer?: string | null;
  sections?: {
    key?: string;
    columns: ReportColumn[];
    totals: Record<string, Raw> | null;
    count: number;
    chunks: number;
  }[];
  /** The points, offer and campaign reports answer in one piece. */
  payload?: unknown;
}
export type ReadChunk = (section: number, chunk: number) => Promise<Raw[][] | null>;

export function buildDocument(s: FileStart, read: ReadChunk, f: Formats): FileDocument {
  const words = parseWords({
    branch: s.settings.branch_label_singular,
    branches: s.settings.branch_label_plural,
    head: s.settings.branch_head_label,
  });
  // Every text with the company's word for a location is made here, before the rows are read.
  return withWords(words ?? NEUTRAL_WORDS, () => build(s, read, f));
}

function build(s: FileStart, read: ReadChunk, f: Formats): FileDocument {
  const w = customerWords(s.settings.customer_label_singular, s.settings.customer_label_plural);
  const own = s.key === "own_report";
  const notes = [own ? t(`reports.own.basesAbout.${s.base ?? "jobs"}`, w) : reportAbout(s.key, w)];
  // Its discount to date is wider than the rest, so the file says so as the screen does.
  if (s.key === "vouchers") notes.push(t("campaignReports.vouchers.note"));
  if (s.key === "month_statement") {
    const month = parseStatement(s.payload);
    if (month && !month.is_over) notes.push(t("monthStatement.notOver", { day: f.day(month.to) }));
  }
  const title = own ? (s.own_name ?? t("reports.own.title")) : reportTitle(s.key, w);
  const payload = s.payload ? payloadSections(s.key, s.payload) : null;
  const sections: FileSection[] =
    payload ??
    (s.sections ?? []).map((x, i) => ({
      heading: x.key ? t(`reports.sections.${x.key}`) : undefined,
      columns: x.columns.map((c) => ({ label: columnLabel(c, w), type: valueType(c.type) })),
      rows: readRows(x.columns, x.chunks, (chunk) => read(i, chunk), w),
      totals: totalCells(x.columns, x.totals)?.map((v, k) => toCell(v, x.columns[k]!, w)) ?? null,
      count: x.count,
    }));
  return {
    company: s.company,
    title: s.customer ? `${title}: ${s.customer}` : title,
    lines: topLines(s, f, w),
    note: notes.join(" "),
    sections,
    words: fileWords(f, s.date_kind === "now"),
  };
}

/** The writers' own words. Also used by other files made with the three writers. */
export const fileWords = (f: Formats, isNow = false): FileDocument["words"] => ({
  total: t("reports.total"),
  rows: (n) => t("reports.rows", { count: n === 1 ? 1 : f.count(n) }),
  pageOf: (page) => t("reports.file.pageOf", { page: f.count(page) }),
  empty: t(isNow ? "reports.emptyNow" : "reports.empty"),
  hour: t("reports.units.hour"),
  minute: t("reports.units.minute"),
});

function topLines(s: FileStart, f: Formats, w: Words): string[] {
  const { from, to } = s.filters;
  const lines: string[] = [];
  if (s.date_kind === "now") lines.push(t("reports.file.now", { day: f.date(s.as_of) }));
  else if (from && to) lines.push(periodText(from, to, f.day));
  const list = (label: string, values: string[] | undefined | null) => {
    if (values?.length)
      lines.push(t("reports.file.filter", { ...w, label, values: values.join(", ") }));
  };
  // The points, offer and campaign reports say themselves which place, or which type, they counted.
  const own = (s.payload ?? {}) as {
    branch_id?: string | null;
    type_label?: string | null;
    branches?: { id: string; name: string }[];
  };
  const one = own.branches?.find((b) => b.id === own.branch_id);
  const places = s.filters.branches ?? (one ? [one.name] : []);
  const type = s.filters.type_label ?? own.type_label;
  list(places.length === 1 ? currentWords().branch : currentWords().branches, places);
  if (!places.length && type)
    list(currentWords().branches, [t("reports.filters.allOfType", { type })]);
  list(t("reports.filters.workspace"), s.filters.workspaces);
  list(t("reports.filters.stage"), s.filters.stages);
  list(t("reports.filters.mode"), s.filters.modes);
  list(t("reports.filters.staff"), s.filters.staff ? [s.filters.staff] : null);
  const time = f.dateTime(s.as_of);
  lines.push(
    s.asked_by
      ? t("reports.file.made", { time, name: s.asked_by })
      : t("reports.file.madeOn", { time }),
  );
  return lines;
}

async function* readRows(
  columns: ReportColumn[],
  chunks: number,
  read: (chunk: number) => Promise<Raw[][] | null>,
  w: Words,
): AsyncGenerator<Cell[][]> {
  // The next piece is fetched while this one is written.
  let next = chunks > 0 ? read(0) : null;
  for (let i = 0; i < chunks; i++) {
    const piece = await next;
    next = i + 1 < chunks ? read(i + 1) : null;
    next?.catch(() => {});
    if (!piece) throw new Error("rows_missing");
    yield piece.map((r) => columns.map((c, k) => toCell(r[k], c, w)));
  }
}

// ---------------------------------------------------------------- points, offers, campaigns

type Row = Record<string, unknown>;
type Spec = [key: string, label: string, type: ValueType];

function table(heading: string, specs: Spec[], rows: Row[], totals: Row | null): FileSection {
  const columns: FileColumn[] = specs.map(([, label, type]) => ({ label, type }));
  const cells = (r: Row) => specs.map(([key]) => (r[key] ?? null) as Cell);
  return {
    heading,
    columns,
    rows: rows.length ? [rows.map(cells)] : [],
    totals: totals && rows.length ? cells(totals) : null,
    count: rows.length,
  };
}

/** The lines of the month-end statement, as on its page; the days nobody closed come first. */
function statementFile(raw: unknown): FileSection[] {
  const s = parseStatement(raw);
  if (!s) throw new Error("failed");
  const k = "monthStatement";
  const open = s.open_days.flatMap((o) => o.days.map((day) => ({ name: o.name, day })));
  return [
    ...(open.length
      ? [
          {
            ...table(
              t(`${k}.openDays.title`),
              [
                ["name", t(`${k}.openDays.column`), "text"],
                ["day", t(`${k}.openDays.day`), "date"],
              ],
              open,
              null,
            ),
            foot: t(`${k}.openDays.about`),
          },
        ]
      : []),
    ...statementSections(s).map((x): FileSection => {
      // A sum at the end is the total row of its table; what a reader must know stands under it.
      const last = x.lines[x.lines.length - 1];
      const sum = last?.strong ? last : null;
      return {
        ...table(
          x.title,
          [
            ["label", t(`${k}.line`), "text"],
            ["amount", t(`${k}.amount`), "money"],
          ],
          (sum ? x.lines.slice(0, -1) : x.lines) as unknown as Row[],
          sum as unknown as Row | null,
        ),
        foot: x.note ?? "",
      };
    }),
  ];
}

function payloadSections(key: string, raw: unknown): FileSection[] {
  if (key === "month_statement") return statementFile(raw);
  if (key === "points") {
    const r = parsePoints(raw);
    if (!r) throw new Error("failed");
    const k = "campaignReports.points";
    const moved = (part: string): Spec[] => [
      ["issued", t(`${k}.${part}.issued`), "decimal"],
      ["redeemed", t(`${k}.${part}.redeemed`), "decimal"],
      ["expired", t(`${k}.${part}.expired`), "decimal"],
      ["reversed", t(`${k}.${part}.reversed`), "decimal"],
    ];
    // A person who may not compare places gets no row for each, only the figures of what they see.
    const place = r.branches.find((b) => b.id === r.branch_id)?.name ?? null;
    const rows = r.rows.length || !r.has_data ? r.rows : [{ name: place, ...r.totals }];
    const windows = (["d30", "d60", "d90"] as const).map((d) => ({
      name: t(`${k}.expiring.${d}`),
      ...r.expiring[d],
    }));
    return [
      table(
        t(`${k}.byBranch.title`),
        [
          ["name", t(`${k}.byBranch.name`), "text"],
          ...moved("byBranch"),
          ["balance", t(`${k}.byBranch.balance`), "decimal"],
        ],
        rows as unknown as Row[],
        { ...r.totals },
      ),
      table(
        t(`${k}.byMonth.title`),
        [["month", t(`${k}.byMonth.month`), "month"], ...moved("byMonth")],
        r.months as unknown as Row[],
        null,
      ),
      table(
        t(`${k}.expiring.title`),
        [
          ["name", t("reports.filters.period"), "text"],
          ["points", t("reports.columns.points"), "decimal"],
          ["customers", t("campaignReports.vouchers.table.customers"), "int"],
        ],
        windows,
        null,
      ),
    ];
  }
  if (key === "vouchers") {
    const r = parseVouchers(raw);
    if (!r) throw new Error("failed");
    const k = "campaignReports.vouchers";
    const rows = r.rows.map((x) => ({
      ...x,
      kind: kindLabel(x.kind),
      codes: x.codes_made === null ? null : `${x.codes_used ?? 0}/${x.codes_made}`,
    }));
    return [
      table(
        t(`${k}.table.title`),
        [
          ["name", t(`${k}.table.name`), "text"],
          ["kind", t(`${k}.table.kind`), "text"],
          ["uses", t(`${k}.table.uses`), "int"],
          ["released", t(`${k}.table.released`), "int"],
          ["net_uses", t(`${k}.table.netUses`), "int"],
          ["discount", t(`${k}.table.discount`), "money"],
          ["customers", t(`${k}.table.customers`), "int"],
          ["sales", t(`${k}.table.sales`), "money"],
          ["budget_amount", t(`${k}.table.budget`), "money"],
          ["discount_to_date", t(`${k}.table.toDate`), "money"],
          ["codes", t(`${k}.table.codes`), "text"],
        ],
        rows,
        { ...r.totals },
      ),
      ...(r.by_branch.length
        ? [
            table(
              t(`${k}.byBranch.title`),
              [
                ["name", t(`${k}.byBranch.name`), "text"],
                ["net_uses", t(`${k}.byBranch.netUses`), "int"],
                ["discount", t(`${k}.byBranch.discount`), "money"],
                ["sales", t(`${k}.byBranch.sales`), "money"],
              ],
              r.by_branch as unknown as Row[],
              null,
            ),
          ]
        : []),
    ];
  }
  const r = parseCampaigns(raw);
  if (!r) throw new Error("failed");
  const k = "campaignReports.campaigns";
  const figures: [string, number, ValueType][] = [
    [t(`${k}.referrals.total`), r.referrals.total, "int"],
    [t(`${k}.referrals.waiting`), r.referrals.waiting, "int"],
    [t(`${k}.referrals.rewarded`), r.referrals.rewarded, "int"],
    [t(`${k}.referrals.cancelled`), r.referrals.cancelled, "int"],
    [t(`${k}.referrals.fromCustomers`), r.referrals.from_customers, "int"],
    [t(`${k}.referrals.fromPromoters`), r.referrals.from_promoters, "int"],
    [t(`${k}.referrals.sales`), r.referrals.sales, "money"],
    [t(`${k}.referrals.rewardPoints`), r.referrals.reward_points, "decimal"],
  ];
  return [
    table(
      t(`${k}.offers.title`),
      [
        ["name", t(`${k}.offers.name`), "text"],
        ["kind", t(`${k}.offers.kind`), "text"],
        ["net_uses", t(`${k}.offers.netUses`), "int"],
        ["customers", t(`${k}.offers.customers`), "int"],
        ["sales", t(`${k}.offers.sales`), "money"],
        ["discount", t(`${k}.offers.discount`), "money"],
        ["discount_percent", t(`${k}.offers.discountPercent`), "percent"],
      ],
      r.offers.rows.map((x) => ({ ...x, kind: kindLabel(x.kind) })),
      { ...r.offers.totals },
    ),
    table(
      t(`${k}.leads.title`),
      [
        ["name", t(`${k}.leads.name`), "text"],
        ["leads", t(`${k}.leads.leads`), "int"],
        ["converted", t(`${k}.leads.converted`), "int"],
        ["open", t(`${k}.leads.open`), "int"],
        ["closed", t(`${k}.leads.closed`), "int"],
        ["conversion_percent", t(`${k}.leads.rate`), "percent"],
        ["sales", t(`${k}.leads.sales`), "money"],
      ],
      r.lead_campaigns.rows as unknown as Row[],
      { ...r.lead_campaigns.totals },
    ),
    // One row, so that each figure keeps its own kind: the sales are an amount.
    {
      heading: t(`${k}.referrals.title`),
      columns: figures.map(([label, , type]) => ({ label, type })),
      rows: [[figures.map(([, value]) => value)]],
      totals: null,
      count: 1,
    },
  ];
}
