"use client";

import Link from "next/link";
import { useState } from "react";
import { Badge, PageHeader, Select, toast, Toggle, useSoftNavigate } from "@/core/ui";
import { t } from "@/core/i18n";
import type { WithKey } from "@/core/idempotency/keyed";
import { useOnce } from "@/core/idempotency/use-once";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import { Segmented } from "@/modules/customers/components/Segmented";
import { formatDialNumber, telHref } from "@/modules/jobs/model";
import {
  WIN_BACK_PAGE,
  WIN_BACK_STATES,
  winBackHref,
  type LeadsResult,
  type Option,
  type WinBackFilters,
  type WinBackList,
  type WinBackRow,
  type WinBackSettings,
} from "../model";

type Assign = WithKey<
  (input: {
    itemId: string;
    staffId: string | null;
  }) => Promise<LeadsResult<{ staff_id: string | null }>>
>;

/** A call's answer in the words of this list: "Interested: convert now" is an order here. */
const outcomeWord = (o: string) =>
  o === "interested_convert" ? t("leads.winBack.ordered") : t(`leads.outcomes.${o}`);

/**
 * The win-back list (Phase 2 section 5): customers without a finished order for the company's
 * number of days, for people who work follow-up calls. The filters are in the address; the
 * database decides who and what shows. Phone first: cards that wrap, never a wide table.
 */
export function WinBackScreen({
  list,
  filters,
  settings,
  countryCode,
  branches,
  workspaces,
  callers,
  canReport,
  assign,
}: {
  list: WinBackList;
  filters: WinBackFilters;
  settings: WinBackSettings;
  countryCode: string;
  branches: Option[];
  workspaces: Option[];
  /** For people who say who calls: who works leads, by location. */
  callers: Record<string, Option[]>;
  canReport: boolean;
  assign: Assign;
}) {
  const formats = useFormats();
  const [pending, navigate] = useSoftNavigate();
  const set = (patch: Partial<WinBackFilters>) =>
    navigate(winBackHref({ ...filters, page: 1, ...patch }));
  const last = Math.max(1, Math.ceil(list.total / WIN_BACK_PAGE));
  const step = (page: number, label: string) => (
    <Link
      className="leads-button-link hd-focusable"
      href={winBackHref({ ...filters, page })}
      scroll={false}
    >
      {label}
    </Link>
  );
  return (
    <div className="leads">
      <PageHeader
        title={t("leads.winBack.title")}
        actions={
          canReport ? (
            <Link className="leads-button-link hd-focusable" href="/reports/win_back">
              {t("leads.winBack.report")}
            </Link>
          ) : undefined
        }
      />
      <p className="leads-muted">
        {t(settings.perWorkspace ? "leads.winBack.introEach" : "leads.winBack.intro", {
          days: settings.lapseDays,
        })}{" "}
        {list.failed ? null : (
          <strong>{t("leads.winBack.total", { n: formats.count(list.total) })}</strong>
        )}
      </p>
      <section className="leads-filters" aria-label={t("leads.winBack.filters")}>
        <Segmented
          label={t("leads.winBack.state")}
          value={filters.state}
          options={WIN_BACK_STATES.map((s) => ({
            value: s,
            label: t(`leads.winBack.states.${s}`),
          }))}
          onChange={(state) => set({ state })}
        />
        {branches.length > 1 || settings.perWorkspace ? (
          <div className="leads-filters__row">
            {branches.length > 1 ? (
              <Field label={t("leads.fields.branch")}>
                <Select
                  value={filters.branchId ?? ""}
                  onChange={(e) => set({ branchId: e.target.value || undefined })}
                  options={[
                    { value: "", label: t("leads.list.allBranches") },
                    ...branches.map((b) => ({ value: b.id, label: b.name })),
                  ]}
                />
              </Field>
            ) : null}
            {settings.perWorkspace ? (
              <Field label={t("leads.winBack.workspace")}>
                <Select
                  value={filters.workspaceId ?? ""}
                  onChange={(e) => set({ workspaceId: e.target.value || undefined })}
                  options={[
                    { value: "", label: t("leads.winBack.allWorkspaces") },
                    ...workspaces.map((w) => ({ value: w.id, label: w.name })),
                  ]}
                />
              </Field>
            ) : null}
          </div>
        ) : null}
        <Toggle
          label={t("leads.winBack.onlyMine")}
          checked={filters.mine}
          onChange={(mine) => set({ mine })}
        />
      </section>
      {list.failed ? (
        <p className="leads-error" role="alert">
          {t("leads.winBack.failed")}
        </p>
      ) : list.rows.length === 0 ? (
        <p className="leads-empty">
          {t(filters.state === "done" ? "leads.winBack.emptyDone" : "leads.winBack.empty")}
        </p>
      ) : (
        <ul
          className="leads-cards hd-live"
          data-refreshing={pending ? "true" : undefined}
          aria-busy={pending || undefined}
        >
          {list.rows.map((r) => (
            <WinBackCard
              key={r.id}
              row={r}
              countryCode={countryCode}
              showPlace={branches.length > 1}
              callers={callers[r.branch_id] ?? []}
              assign={assign}
            />
          ))}
        </ul>
      )}
      {last > 1 ? (
        <nav className="leads-pager" aria-label={t("leads.winBack.pages")}>
          <span className="leads-muted" role="status">
            {t("leads.winBack.showing", {
              from: formats.count((filters.page - 1) * WIN_BACK_PAGE + 1),
              to: formats.count(Math.min(list.total, filters.page * WIN_BACK_PAGE)),
              total: formats.count(list.total),
            })}
          </span>
          {filters.page > 1 ? step(filters.page - 1, t("leads.winBack.previous")) : null}
          {filters.page < last ? step(filters.page + 1, t("leads.winBack.next")) : null}
        </nav>
      ) : null}
    </div>
  );
}

function WinBackCard({
  row,
  countryCode,
  showPlace,
  callers,
  assign,
}: {
  row: WinBackRow;
  countryCode: string;
  showPlace: boolean;
  callers: Option[];
  assign: Assign;
}) {
  const formats = useFormats();
  const who = row.name ?? t("leads.list.noName");
  const open = !row.done_at;
  return (
    <li className="leads-card">
      <div className="leads-card__main leads-card__main--static">
        <span className="leads-card__top">
          <span className="leads-card__name">{who}</span>
          {row.workspace_name ? <Badge tone="neutral">{row.workspace_name}</Badge> : null}
        </span>
        {row.mobile ? (
          <a className="leads-card__mobile hd-focusable" href={telHref(row.mobile, countryCode)}>
            {formatDialNumber(row.mobile)}
          </a>
        ) : null}
        <span className="leads-card__meta">
          <span>
            {t("leads.winBack.lastOrder", {
              number: row.last_order ?? "",
              date: formats.day(row.last_on),
              days: formats.count(row.days),
            })}
          </span>
          <span>{t("leads.winBack.orders", { n: formats.count(row.orders) })}</span>
          {row.spent !== null ? (
            <span>{t("leads.winBack.spent", { amount: formats.money(row.spent) })}</span>
          ) : null}
          {showPlace ? <span>{row.branch_name}</span> : null}
        </span>
        <span className="leads-card__meta">
          {row.done_at ? (
            <span>
              {t("leads.winBack.doneAt", {
                when: formats.date(row.done_at),
                outcome: row.last_outcome ? outcomeWord(row.last_outcome) : "",
              })}
            </span>
          ) : row.last_outcome ? (
            <span>
              {t("leads.winBack.lastOutcome", { outcome: outcomeWord(row.last_outcome) })}
            </span>
          ) : null}
          {row.call_at ? (
            <span>{t("leads.winBack.callAt", { when: formats.dateTime(row.call_at) })}</span>
          ) : null}
          {row.can_assign ? null : row.caller ? (
            <span>{t("leads.winBack.callerIs", { name: row.caller })}</span>
          ) : null}
        </span>
        {row.can_assign ? (
          <CallerSelect row={row} who={who} callers={callers} assign={assign} />
        ) : null}
      </div>
      <Link
        className="leads-card__go hd-focusable"
        href={`/follow-ups/${row.id}`}
        aria-label={t(open ? "leads.winBack.callFor" : "leads.winBack.openFor", { who })}
      >
        {t(open ? "leads.winBack.call" : "leads.winBack.open")}
      </Link>
    </li>
  );
}

/** Who should call, saved as it is chosen. A refused choice goes back to the name before it. */
function CallerSelect({
  row,
  who,
  callers,
  assign,
}: {
  row: WinBackRow;
  who: string;
  callers: Option[];
  assign: Assign;
}) {
  const once = useOnce();
  const [value, setValue] = useState(row.caller_id ?? "");
  const [busy, setBusy] = useState(false);
  const people = [
    ...(row.caller_id && row.caller && !callers.some((c) => c.id === row.caller_id)
      ? [{ id: row.caller_id, name: row.caller }]
      : []),
    ...callers,
  ];
  const pick = async (next: string) => {
    const before = value;
    setValue(next);
    setBusy(true);
    const r = await once(({ requestKey, ...pickOf }) => assign(pickOf, requestKey), {
      itemId: row.id,
      staffId: next || null,
    });
    setBusy(false);
    if (!r.ok) {
      setValue(before);
      toast.error(r.errors.map((e) => t(`leads.errors.${e}`)).join(" "));
      return;
    }
    const name = people.find((p) => p.id === next)?.name;
    toast.success(
      name
        ? t("leads.winBack.callerSaved", { name, who })
        : t("leads.winBack.callerCleared", { who }),
    );
  };
  return (
    <span className="leads-card__caller">
      <span aria-hidden="true">{t("leads.winBack.caller")}</span>
      <Select
        aria-label={t("leads.winBack.callerFor", { who })}
        value={value}
        disabled={busy}
        onChange={(e) => void pick(e.target.value)}
        options={[
          { value: "", label: t("leads.winBack.callerNone") },
          ...people.map((p) => ({ value: p.id, label: p.name })),
        ]}
      />
    </span>
  );
}
