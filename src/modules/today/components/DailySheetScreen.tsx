"use client";

import Link from "next/link";
import { Button, Icon, PageHeader, Select, useSoftNavigate } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime } from "@/core/dates";
import { Field } from "@/modules/customers/components/Field";
import { formatDay } from "@/modules/field/model";
import {
  sheetFileName,
  sheetHref,
  shiftDay,
  type DailySheet,
  type SheetJob,
  type TodayBranch,
} from "../model";

/**
 * The daily job sheet (Phase 1 section 12): a printable list of one branch's jobs for one day.
 * "Download PDF" opens the browser's print window, where "Save as PDF" keeps a file; the page
 * prints as a clean A4 sheet without the menu (DL-151). On a phone the rows become cards, so
 * nothing scrolls sideways.
 */
export function DailySheetScreen({
  sheet,
  branches,
  customerLabel,
}: {
  sheet: DailySheet;
  branches: TodayBranch[];
  customerLabel: string;
}) {
  // Another branch or day replaces only the sheet; the old one stays, dimmed, until the new one is
  // ready, and the page keeps its scroll (standard 8.1 section 25.6).
  const [pending, navigate] = useSoftNavigate();
  const day = sheet.day;
  const dayText = formatDay(day, sheet.time_zone);
  const go = (branchId: string, d: string | null) => navigate(sheetHref(branchId, d));
  const soft = (href: string) => (e: React.MouseEvent<HTMLAnchorElement>) => {
    if (e.metaKey || e.ctrlKey || e.shiftKey || e.button !== 0) return; // a new tab stays a new tab
    e.preventDefault();
    navigate(href);
  };

  const download = () => {
    const before = document.title;
    // Browsers suggest the page title as the PDF's file name.
    document.title = sheetFileName(sheet.branch.name, day);
    // Some browsers do not wait for the print window; put the title back only once it closes.
    window.addEventListener("afterprint", () => (document.title = before), { once: true });
    window.print();
  };

  return (
    <div className="app-stack today-sheet">
      <div className="today-noprint">
        <PageHeader
          title={t("today.sheet.title")}
          breadcrumbs={[t("today.sheet.breadcrumb")]}
          meta={<span className="today-muted">{t("today.sheet.downloadHint")}</span>}
          actions={
            <div className="today-actions">
              <Button variant="primary" icon={<Icon name="receipt" size={16} />} onClick={download}>
                {t("today.sheet.download")}
              </Button>
            </div>
          }
        />
      </div>

      <div className="today-sheet__controls today-noprint">
        {branches.length > 1 ? (
          <div className="today-filter">
            <Field label={t("today.sheet.branch")}>
              <Select
                value={sheet.branch.id}
                onChange={(e) => go(e.target.value, day === sheet.today ? null : day)}
                options={branches.map((b) => ({ value: b.id, label: b.name }))}
              />
            </Field>
          </div>
        ) : null}
        <div className="today-actions" role="group" aria-label={t("today.sheet.day")}>
          <Link
            className="today-link-button today-link-button--quiet"
            href={sheetHref(sheet.branch.id, shiftDay(day, -1))}
            onClick={soft(sheetHref(sheet.branch.id, shiftDay(day, -1)))}
          >
            {t("today.sheet.previous")}
          </Link>
          {day !== sheet.today ? (
            <Link
              className="today-link-button today-link-button--quiet"
              href={sheetHref(sheet.branch.id, null)}
              onClick={soft(sheetHref(sheet.branch.id, null))}
            >
              {t("today.sheet.today")}
            </Link>
          ) : null}
          <Link
            className="today-link-button today-link-button--quiet"
            href={sheetHref(sheet.branch.id, shiftDay(day, 1))}
            onClick={soft(sheetHref(sheet.branch.id, shiftDay(day, 1)))}
          >
            {t("today.sheet.next")}
          </Link>
        </div>
      </div>

      <article
        className="today-print hd-live"
        data-refreshing={pending ? "true" : undefined}
        aria-busy={pending || undefined}
        aria-labelledby="today-sheet-heading"
      >
        <header className="today-print__head">
          <h2 id="today-sheet-heading" className="today-print__title">
            {t("today.sheet.heading", { branch: sheet.branch.name, day: dayText })}
          </h2>
          <p className="today-muted">
            {t("today.sheet.count", { count: sheet.jobs.length })} ·{" "}
            <span suppressHydrationWarning>
              {t("today.sheet.generated", {
                time: `${formatDay(sheet.generated_at, sheet.time_zone)} ${formatClockTime(
                  new Date(sheet.generated_at),
                  sheet.time_zone,
                )}`,
              })}
            </span>
          </p>
        </header>
        {sheet.truncated ? (
          <p className="today-sheet__cut" role="status">
            {t("today.sheet.truncated")}
          </p>
        ) : null}
        {sheet.jobs.length === 0 ? (
          <p className="today-muted">{t("today.sheet.none")}</p>
        ) : (
          <table className="today-table">
            <thead>
              <tr>
                <th scope="col">{t("today.sheet.colNumber")}</th>
                <th scope="col">{customerLabel}</th>
                <th scope="col">{t("today.sheet.colAddress")}</th>
                <th scope="col">{t("today.sheet.colWorkspace")}</th>
                <th scope="col">{t("today.sheet.colStaff")}</th>
                <th scope="col">{t("today.sheet.colStage")}</th>
              </tr>
            </thead>
            <tbody>
              {sheet.jobs.map((j) => (
                <SheetRow
                  key={j.id}
                  job={j}
                  customerLabel={customerLabel}
                  timeZone={sheet.time_zone}
                />
              ))}
            </tbody>
          </table>
        )}
      </article>
    </div>
  );
}

function SheetRow({
  job,
  customerLabel,
  timeZone,
}: {
  job: SheetJob;
  customerLabel: string;
  timeZone: string;
}) {
  return (
    <tr data-carried={job.is_carried_over ? "true" : undefined}>
      <td data-label={t("today.sheet.colNumber")}>
        <Link href={`/jobs/${job.id}`} className="today-number">
          {job.job_number}
        </Link>
        {job.is_carried_over ? (
          <span className="today-tag">
            {t("today.sheet.carriedOver", { date: formatDay(job.due_on, timeZone) })}
          </span>
        ) : null}
        {job.is_deferred ? <span className="today-tag">{t("today.sheet.deferred")}</span> : null}
        {job.requested_window ? (
          <span className="today-muted today-cell-sub">
            {t("today.sheet.window", { window: job.requested_window })}
          </span>
        ) : null}
      </td>
      <td data-label={customerLabel}>
        {job.is_number_pending && !job.customer_name
          ? t("today.sheet.numberPending")
          : (job.customer_name ?? "")}
      </td>
      <td data-label={t("today.sheet.colAddress")}>{job.address ?? t("today.sheet.noAddress")}</td>
      <td data-label={t("today.sheet.colWorkspace")}>{job.workspace_name}</td>
      <td data-label={t("today.sheet.colStaff")}>{job.staff ?? t("today.sheet.nobody")}</td>
      <td data-label={t("today.sheet.colStage")}>{job.stage_name}</td>
    </tr>
  );
}
