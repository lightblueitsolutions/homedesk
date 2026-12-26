"use client";

import { ArrowDown, ArrowUp } from "lucide-react";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { keyed } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import {
  ActionButton,
  Button,
  Dialog,
  Input,
  PageHeader,
  Select,
  Toggle,
  ToggleList,
} from "@/core/ui";
import { EmptyState } from "@/modules/campaign-reports/components/ReportParts";
import { Field } from "@/modules/customers/components/Field";
import {
  columnLabel,
  errorText,
  type OwnOptions,
  type OwnReport,
  type ReportFilters,
  type ReportOptions,
  type ReportPage,
  type Words,
} from "../model";
import { previewOwnReport, removeOwnReport, saveOwnReport } from "../server/actions";
import { ReportFilterFields } from "./ReportFilterFields";
import { BackToReports, Rows } from "./ReportScreen";
import "@/modules/campaign-reports/components/campaign-reports.css";
import "./reports.css";

interface Choice {
  key: string;
  on: boolean;
}
/** The columns of a base: the kept ones first, in their order, then the rest, switched off. */
export function choicesFor(all: { key: string }[], kept: readonly string[] | undefined): Choice[] {
  const known = new Set(all.map((c) => c.key));
  const first = (kept ?? all.map((c) => c.key)).filter((k) => known.has(k));
  return [
    ...first.map((key) => ({ key, on: true })),
    ...all.filter((c) => !first.includes(c.key)).map((c) => ({ key: c.key, on: false })),
  ];
}
export function moved<T>(list: T[], from: number, by: -1 | 1): T[] {
  const to = from + by;
  if (to < 0 || to >= list.length) return list;
  const next = [...list];
  [next[from], next[to]] = [next[to]!, next[from]!];
  return next;
}

/**
 * Making or changing a report of one's own: what it is about, its columns in any order, filters, a
 * name, and the roles it is shared with. The preview is read as the person themselves. Readers never
 * get the maker's rows or columns: the database puts the report together again for each of them.
 */
export function OwnReportForm({
  own,
  filterOptions,
  report,
  words,
}: {
  own: OwnOptions;
  /** The filter choices of each base. */
  filterOptions: Record<string, ReportOptions>;
  /** The report being changed; none for a new one. */
  report?: OwnReport;
  words: Words;
}) {
  const formats = useFormats();
  const router = useRouter();
  const columnsOf = (b: string) => own.bases.find((x) => x.base === b)?.columns ?? [];
  const [base, setBase] = useState(report?.base ?? own.bases[0]?.base ?? "");
  const [choices, setChoices] = useState(() => choicesFor(columnsOf(base), report?.columns));
  const [filters, setFilters] = useState<ReportFilters>(report?.filters ?? { period: "last_30" });
  const [name, setName] = useState(report?.name ?? "");
  const [roles, setRoles] = useState<string[]>(report?.shared_role_ids ?? []);
  const [error, setError] = useState<string | null>(null);
  const [removing, setRemoving] = useState(false);
  const [preview, setPreview] = useState<{ of: string; page: ReportPage | null } | null>(null);

  const columns = choices.filter((c) => c.on).map((c) => c.key);
  const question = JSON.stringify({ base, columns, filters });
  const latest = useRef(question);
  useEffect(() => {
    latest.current = question;
    const asked = JSON.parse(question) as {
      base: string;
      columns: string[];
      filters: ReportFilters;
    };
    if (asked.columns.length === 0) return;
    // Waits for a pause, so ten quick switches ask once.
    const timer = setTimeout(() => {
      void previewOwnReport(asked)
        .catch(() => null)
        .then((page) => {
          if (latest.current === question) setPreview({ of: question, page });
        });
    }, 400);
    return () => clearTimeout(timer);
  }, [question]);

  const save = async () => {
    setError(null);
    if (name.trim().length < 2) return setError(errorText("name_invalid"));
    if (columns.length === 0) return setError(t("reports.own.previewEmpty"));
    const r = await keyed(
      saveOwnReport,
      "OwnReportForm.saveOwnReport",
    )({
      id: report?.id,
      base,
      name,
      columns,
      filters,
      shared_role_ids: roles,
    }).catch(() => ({ ok: false, error: "failed" }) as const);
    if (!r.ok) return setError(errorText(r.error));
    router.push(`/reports/own/${r.data.id}`);
    router.refresh();
  };
  const remove = async () => {
    if (!report) return;
    const r = await keyed(
      removeOwnReport,
      "OwnReportForm.removeOwnReport",
    )(report.id).catch(() => ({ ok: false, error: "failed" }) as const);
    setRemoving(false);
    if (!r.ok) return setError(errorText(r.error));
    router.push("/reports");
    router.refresh();
  };

  const label = (key: string) => columnLabel({ key }, words);
  const options = filterOptions[base];
  return (
    <div className="app-stack cr rp">
      <PageHeader
        title={t(report ? "reports.own.editTitle" : "reports.own.make")}
        breadcrumbs={[t("reports.title")]}
      />
      <BackToReports />
      <section className="cr-panel rp-own">
        <div className="rp-own__fields">
          <Field label={t("reports.own.name")} hint={t("reports.own.nameHint")}>
            <Input value={name} maxLength={80} onChange={(e) => setName(e.target.value)} />
          </Field>
          <Field
            label={t("reports.own.base")}
            hint={t(`reports.own.basesAbout.${base}`, { ...words })}
          >
            <Select
              value={base}
              onChange={(e) => {
                const next = e.target.value;
                setBase(next);
                setChoices(choicesFor(columnsOf(next), undefined));
                // A stage or payment mode of the old subject may mean nothing in the new one.
                setFilters(({ period, from, to, branch_id, type_label }) => ({
                  period,
                  from,
                  to,
                  branch_id,
                  type_label,
                }));
              }}
              options={own.bases.map((b) => ({
                value: b.base,
                label: t(`reports.own.bases.${b.base}`, { ...words }),
              }))}
            />
          </Field>
        </div>
      </section>
      <section className="cr-panel" aria-labelledby="rp-cols">
        <h2 id="rp-cols" className="cr-panel__title">
          {t("reports.own.columns")}
        </h2>
        <p className="cr-muted">{t("reports.own.columnsHint")}</p>
        <ul className="rp-columns">
          {choices.map((c, i) => (
            <li key={c.key}>
              <Toggle
                label={label(c.key)}
                checked={c.on}
                onChange={(on) =>
                  setChoices((list) => list.map((x) => (x.key === c.key ? { ...x, on } : x)))
                }
              />
              <button
                type="button"
                className="rp-move hd-focusable"
                aria-label={t("reports.own.up", { name: label(c.key) })}
                disabled={i === 0}
                onClick={() => setChoices((list) => moved(list, i, -1))}
              >
                <ArrowUp size={18} aria-hidden="true" />
              </button>
              <button
                type="button"
                className="rp-move hd-focusable"
                aria-label={t("reports.own.down", { name: label(c.key) })}
                disabled={i === choices.length - 1}
                onClick={() => setChoices((list) => moved(list, i, 1))}
              >
                <ArrowDown size={18} aria-hidden="true" />
              </button>
            </li>
          ))}
        </ul>
      </section>
      {options ? (
        <section className="cr-panel" aria-labelledby="rp-filters">
          <h2 id="rp-filters" className="cr-panel__title">
            {t("reports.own.filters")}
          </h2>
          <div className="rp-own__fields">
            <ReportFilterFields options={options} value={filters} onChange={setFilters} />
          </div>
        </section>
      ) : null}
      {own.roles.length > 0 ? (
        <section className="cr-panel" aria-labelledby="rp-share">
          <h2 id="rp-share" className="cr-panel__title">
            {t("reports.own.share")}
          </h2>
          <p className="cr-muted">{t("reports.own.shareHint")}</p>
          <ToggleList
            showBulk={false}
            items={own.roles.map((r) => ({
              id: r.id,
              label: r.name,
              checked: roles.includes(r.id),
            }))}
            onChange={(id, on) =>
              setRoles((list) => (on ? [...list, id] : list.filter((x) => x !== id)))
            }
          />
        </section>
      ) : null}
      <section aria-labelledby="rp-preview" className="rp-group" aria-live="polite">
        <h2 id="rp-preview" className="rp-group__title">
          {t("reports.own.preview")}
        </h2>
        <p className="cr-muted">{t("reports.own.previewHint")}</p>
        {columns.length === 0 ? (
          <EmptyState>{t("reports.own.previewEmpty")}</EmptyState>
        ) : preview?.page ? (
          <Rows
            title={name.trim() || t(`reports.own.bases.${preview.page.base ?? base}`, { ...words })}
            columns={preview.page.columns}
            rows={preview.page.rows}
            totals={preview.page.totals}
            count={preview.page.count}
            words={words}
            formats={formats}
          />
        ) : preview?.of === question ? (
          <EmptyState>{t("reports.filters.tooLong")}</EmptyState>
        ) : (
          <EmptyState>{t("core.feel.loading")}</EmptyState>
        )}
      </section>
      {error ? (
        <p className="rp-error" role="alert">
          {error}
        </p>
      ) : null}
      <div className="rp-actions">
        <ActionButton variant="primary" doneLabel={false} onAction={save}>
          {t("reports.own.save")}
        </ActionButton>
        <Button onClick={() => router.push(report ? `/reports/own/${report.id}` : "/reports")}>
          {t("reports.own.cancel")}
        </Button>
        {report ? (
          <Button variant="danger" onClick={() => setRemoving(true)}>
            {t("reports.own.remove")}
          </Button>
        ) : null}
      </div>
      <Dialog
        open={removing}
        title={t("reports.own.removeTitle")}
        onClose={() => setRemoving(false)}
        footer={
          <>
            <Button onClick={() => setRemoving(false)}>{t("reports.own.keep")}</Button>
            <ActionButton variant="danger" doneLabel={false} onAction={remove}>
              {t("reports.own.remove")}
            </ActionButton>
          </>
        }
      >
        <p>{t("reports.own.removeText")}</p>
      </Dialog>
    </div>
  );
}
