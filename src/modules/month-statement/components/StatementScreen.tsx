import Link from "next/link";
import { Card, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import type { WithKey } from "@/core/idempotency/keyed";
import type { Formats } from "@/core/regional/bound";
import { SoftFilterForm } from "@/modules/campaign-reports/components/SoftFilterForm";
import { Field } from "@/modules/customers/components/Field";
import { DownloadButton } from "@/modules/reports/components/DownloadButton";
import { BackToReports } from "@/modules/reports/components/ReportScreen";
import { placeChoices, reportAbout, reportHref, type Words } from "@/modules/reports/model";
import {
  monthsToChoose,
  statementSections,
  type MonthStatement,
  type SaveAnswer,
  type StatementSection,
} from "../model";
import { LeftSwitch } from "./LeftSwitch";
import "./month-statement.css";

/** Days shown for a location before the rest is folded away. */
const DAYS_SHOWN = 6;

/**
 * One month of one location (Phase 2 section 11.5): days nobody closed first, then every line with
 * the way to the report it comes from.
 */
export function StatementScreen({
  statement: s,
  month,
  words,
  formats: f,
  isOwner,
  saveLeft,
}: {
  statement: MonthStatement;
  /** "2026-11" */
  month: string;
  words: Words;
  formats: Formats;
  isOwner: boolean;
  saveLeft: WithKey<(input: { isShown: boolean }) => Promise<SaveAnswer>>;
}) {
  const place = s.branch_id ?? `type:${s.type_label ?? ""}`;
  const places = placeChoices(s);
  const months = monthsToChoose(s.today);
  if (!months.includes(month)) months.push(month);
  return (
    <div className="app-stack cr mst">
      <PageHeader
        title={t("monthStatement.title")}
        breadcrumbs={[t("reports.title")]}
        actions={
          s.can_export ? (
            <DownloadButton
              reportKey="month_statement"
              filters={{
                from: s.from,
                to: s.to,
                branch_id: s.branch_id ?? undefined,
                type_label: s.branch_id ? undefined : (s.type_label ?? undefined),
              }}
            />
          ) : undefined
        }
      />
      <BackToReports />
      <p className="cr-muted">{reportAbout("month_statement", words)}</p>
      <section className="cr-filters" aria-label={t("monthStatement.month")}>
        <SoftFilterForm
          key={`${month}|${place}`}
          path="/reports/month_statement"
          className="cr-filters__form"
        >
          <Field label={t("monthStatement.month")}>
            <Select
              name="m"
              defaultValue={month}
              options={months.map((m) => ({ value: m, label: f.month(m) }))}
            />
          </Field>
          {s.branches.length > 1 ? (
            <Field label={t("campaignReports.common.branch")}>
              <Select name="b" defaultValue={place} options={places} />
            </Field>
          ) : null}
        </SoftFilterForm>
      </section>
      {s.is_over ? null : (
        <p className="cr-muted" role="status">
          {t("monthStatement.notOver", { day: f.day(s.to) })}
        </p>
      )}
      {s.open_days.length ? <OpenDays days={s.open_days} formats={f} /> : null}
      <div className="mst-sections">
        {statementSections(s).map((section) => (
          <Section key={section.key} section={section} formats={f} />
        ))}
      </div>
      {isOwner ? <LeftSwitch isShown={s.is_left_shown} save={saveLeft} /> : null}
    </div>
  );
}

function OpenDays({ days, formats: f }: { days: MonthStatement["open_days"]; formats: Formats }) {
  const link = (branch: string, day: string) => (
    <Link
      key={day}
      className="mst-day"
      href={reportHref("day_end", { branch_id: branch, from: day, to: day })}
    >
      {f.day(day)}
    </Link>
  );
  return (
    <Card title={t("monthStatement.openDays.title")} subtitle={t("monthStatement.openDays.about")}>
      <ul className="mst-open">
        {days.map((o) => (
          <li key={o.branch_id}>
            <b>{o.name}</b>
            <span className="mst-days">
              {o.days.slice(0, DAYS_SHOWN).map((d) => link(o.branch_id, d))}
            </span>
            {o.days.length > DAYS_SHOWN ? (
              <details>
                <summary>
                  {t("monthStatement.openDays.more", { count: f.count(o.days.length) })}
                </summary>
                <span className="mst-days">
                  {o.days.slice(DAYS_SHOWN).map((d) => link(o.branch_id, d))}
                </span>
              </details>
            ) : null}
          </li>
        ))}
      </ul>
    </Card>
  );
}

function Section({ section: s, formats: f }: { section: StatementSection; formats: Formats }) {
  return (
    <Card title={s.title} subtitle={s.note} flush>
      <table className="mst-table">
        <thead className="hd-sr-only">
          <tr>
            <th scope="col">{t("monthStatement.line")}</th>
            <th scope="col">{t("monthStatement.amount")}</th>
          </tr>
        </thead>
        <tbody>
          {s.lines.map((l) => (
            <tr key={l.key} className={l.strong ? "mst-strong" : undefined}>
              <th scope="row">
                {l.href ? (
                  <Link className="mst-link" href={l.href}>
                    {l.label}
                  </Link>
                ) : (
                  l.label
                )}
              </th>
              <td>{f.money(l.amount)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </Card>
  );
}
