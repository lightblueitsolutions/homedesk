"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { ActionButton, Badge, Button, Input, PageHeader, Select, Tabs, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import { formatDialNumber, telHref } from "@/modules/jobs/model";
import {
  LIST_VIEWS,
  problemText,
  repeatText,
  type CallList,
  type CallRow,
  type ListFilters,
  type ListView,
  type Option,
  type PlanList,
  type PlanRow,
} from "../model";
import { ListPlace } from "./list-place";
import { StatusBadge } from "./parts";

export type ListTab = "list" | "calls" | "declined";

export interface ListActions {
  refresh: (f: ListFilters) => Promise<PlanList | null>;
  refreshCalls: (f: { mine: boolean; branchId: string }) => Promise<CallList | null>;
}

const EMPTY: ListFilters = {
  view: "all",
  planType: "",
  workspaceId: "",
  branchId: "",
  search: "",
  page: 1,
};

/**
 * Recurring orders (Phase 2 section 5): all of them with filters, the calls that are due, and the
 * customers who said no. Each part asks the database only when it is opened.
 */
export function RecurringListScreen({
  tab: start,
  view,
  branchId,
  plans,
  calls,
  canManage,
  branches,
  workspaces,
  countryCode,
  saidNoWhenAsked,
  actions,
}: {
  tab: ListTab;
  /** What the page was opened with. */
  view: ListView;
  branchId: string;
  plans: PlanList | null;
  calls: CallList | null;
  canManage: boolean;
  branches: Option[];
  workspaces: Option[];
  countryCode: string;
  /** Under the refused recurring orders: who said no when a next step suggested one. */
  saidNoWhenAsked?: ReactNode;
  actions: ListActions;
}) {
  const [tab, setTab] = useState<ListTab>(start);
  return (
    <div className="cmp">
      <PageHeader
        title={t("recurring.list.title")}
        breadcrumbs={[t("recurring.nav.group")]}
        actions={
          canManage ? (
            <Link className="cmp-button-link cmp-button-link--primary" href="/recurring/new">
              {t("recurring.list.new")}
            </Link>
          ) : undefined
        }
        tabs={
          <Tabs
            items={(["list", "calls", "declined"] as const).map((id) => ({
              id,
              label: t(`recurring.tabs.${id}`),
            }))}
            value={tab}
            onChange={(id) => {
              setTab(id as ListTab);
              window.history.replaceState(null, "", id === "list" ? "/recurring" : `?tab=${id}`);
            }}
          />
        }
      />
      {tab === "calls" ? (
        <Calls
          key="calls"
          initial={start === "calls" ? calls : null}
          branchId={branchId}
          branches={branches}
          countryCode={countryCode}
          refresh={actions.refreshCalls}
        />
      ) : (
        <Plans
          key={tab}
          start={tab === "declined" ? "declined" : view}
          branchId={branchId}
          declined={tab === "declined"}
          initial={start === tab ? plans : null}
          branches={branches}
          workspaces={workspaces}
          countryCode={countryCode}
          refresh={actions.refresh}
          under={tab === "declined" ? saidNoWhenAsked : null}
        />
      )}
    </div>
  );
}

/** Loads when a filter changes; a late answer never replaces a newer one. */
function useList<F, T>(filters: F, initial: T | null, refresh: (f: F) => Promise<T | null>) {
  const [list, setList] = useState(initial);
  const [busy, setBusy] = useState(initial === null);
  const [failed, setFailed] = useState(false);
  const asked = useRef(0);
  const load = useCallback(
    async (f: F) => {
      const mine = ++asked.current;
      setBusy(true);
      const next = await refresh(f).catch(() => null);
      if (mine !== asked.current) return;
      setBusy(false);
      setFailed(next === null);
      if (next) setList(next);
    },
    [refresh],
  );
  const loaded = useRef(initial === null ? null : filters);
  useEffect(() => {
    if (loaded.current === filters) return;
    const first = loaded.current === null;
    loaded.current = filters;
    const id = setTimeout(() => void load(filters), first ? 0 : 250);
    return () => {
      clearTimeout(id);
      if (first) loaded.current = null;
    };
  }, [filters, load]);
  return { list, busy, failed, load };
}

function Plans({
  start,
  branchId,
  declined,
  initial,
  branches,
  workspaces,
  countryCode,
  refresh,
  under,
}: {
  start: ListView;
  branchId: string;
  declined: boolean;
  initial: PlanList | null;
  branches: Option[];
  workspaces: Option[];
  countryCode: string;
  refresh: ListActions["refresh"];
  /** Stands under the list and follows its filters. */
  under: ReactNode;
}) {
  const [filters, setFilters] = useState<ListFilters>({
    ...EMPTY,
    view: start,
    branchId,
  });
  const { list, busy, failed, load } = useList(filters, initial, refresh);
  const set = (patch: Partial<ListFilters>) => setFilters((f) => ({ ...f, page: 1, ...patch }));
  const pages = list ? Math.max(1, Math.ceil(list.total / list.page_size)) : 1;
  const { workspaceId, search, planType } = filters;
  const place = useMemo(
    () => (planType ? null : { branchId: filters.branchId, workspaceId, search }),
    [filters.branchId, workspaceId, search, planType],
  );
  const withAll = (key: string, rows: Option[]) => [
    { value: "", label: t(key) },
    ...rows.map((r) => ({ value: r.id, label: r.name })),
  ];
  return (
    <>
      <div className="cmp-filters">
        <div className="cmp-filters__row">
          <Field label={t("recurring.list.search")}>
            <Input
              type="search"
              value={filters.search}
              maxLength={80}
              placeholder={t("recurring.list.searchHint")}
              onChange={(e) => set({ search: e.target.value })}
            />
          </Field>
          {declined ? null : (
            <Field label={t("recurring.fields.status")}>
              <Select
                value={filters.view}
                onChange={(e) => set({ view: e.target.value as ListView })}
                options={LIST_VIEWS.map((v) => ({
                  value: v,
                  label: list
                    ? t("recurring.views.withCount", {
                        name: t(`recurring.views.${v}`),
                        count: list.counts[v],
                      })
                    : t(`recurring.views.${v}`),
                }))}
              />
            </Field>
          )}
          <Field label={t("recurring.fields.kind")}>
            <Select
              value={filters.planType}
              onChange={(e) => set({ planType: e.target.value as ListFilters["planType"] })}
              options={[
                { value: "", label: t("recurring.list.allTypes") },
                { value: "standing_order", label: t("recurring.type.standing_order") },
                { value: "reminder", label: t("recurring.type.reminder") },
              ]}
            />
          </Field>
          {workspaces.length > 1 ? (
            <Field label={t("recurring.fields.workspace")}>
              <Select
                value={filters.workspaceId}
                onChange={(e) => set({ workspaceId: e.target.value })}
                options={withAll("recurring.list.allWorkspaces", workspaces)}
              />
            </Field>
          ) : null}
          {branches.length > 1 ? (
            <Field label={t("recurring.fields.branch")}>
              <Select
                value={filters.branchId}
                onChange={(e) => set({ branchId: e.target.value })}
                options={withAll("recurring.list.allBranches", branches)}
              />
            </Field>
          ) : null}
          <ActionButton
            variant="secondary"
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            onAction={() => load(filters)}
          >
            {t("recurring.common.refresh")}
          </ActionButton>
        </div>
      </div>
      {failed ? (
        <p className="cmp-error" role="alert">
          {t("recurring.list.failed")}
        </p>
      ) : null}
      {list && !list.rows.length ? (
        <p className="cmp-empty">
          {t(declined ? "recurring.list.emptyDeclined" : "recurring.list.empty")}
        </p>
      ) : null}
      <ul className="cmp-cards" aria-busy={busy}>
        {(list?.rows ?? []).map((r) => (
          <PlanCard key={r.id} row={r} countryCode={countryCode} />
        ))}
      </ul>
      {pages > 1 ? (
        <nav className="rec-pages" aria-label={t("recurring.list.title")}>
          <Button
            variant="secondary"
            disabled={busy || filters.page <= 1}
            onClick={() => set({ page: filters.page - 1 })}
          >
            {t("recurring.list.previous")}
          </Button>
          <span>{t("recurring.list.page", { page: filters.page, pages })}</span>
          <Button
            variant="secondary"
            disabled={busy || filters.page >= pages}
            onClick={() => set({ page: filters.page + 1 })}
          >
            {t("recurring.list.nextPage")}
          </Button>
        </nav>
      ) : null}
      <ListPlace.Provider value={place}>{under}</ListPlace.Provider>
    </>
  );
}

function PlanCard({ row: r, countryCode }: { row: PlanRow; countryCode: string }) {
  const formats = useFormats();
  const ended = Boolean(r.ended_at);
  return (
    <li className="cmp-card">
      <div className="cmp-card__top">
        <Link className="cmp-link cmp-card__number" href={`/recurring/${r.id}`}>
          {r.customer_name ?? t("recurring.common.noName")}
        </Link>
        <StatusBadge status={r.status} />
        <Badge tone="neutral" dot={false}>
          {t(`recurring.type.${r.plan_type}`)}
        </Badge>
        {r.is_ending ? (
          <Badge tone="warn" dot={false}>
            {t("recurring.views.ending")}
          </Badge>
        ) : null}
      </div>
      <p className="cmp-text">{r.needs_text}</p>
      <div className="cmp-card__meta">
        {r.person_name ? <span>{r.person_name}</span> : null}
        <span>{repeatText(r)}</span>
        {r.status === "active" && r.next_on ? (
          <span>{t("recurring.list.next", { date: formats.weekday(r.next_on) })}</span>
        ) : null}
        {ended ? null : <span>{t("recurring.list.ends", { date: formats.date(r.ends_on) })}</span>}
        {r.workspace_name ? <span>{r.workspace_name}</span> : null}
        {r.branch_name ? <span>{r.branch_name}</span> : null}
        {r.signed_by ? <span>{t("recurring.list.offeredBy", { name: r.signed_by })}</span> : null}
      </div>
      {r.status === "declined" ? (
        <div className="cmp-card__meta">
          {r.ended_at ? (
            <span>{t("recurring.list.saidNoOn", { date: formats.date(r.ended_at) })}</span>
          ) : null}
          {r.declined_reason ? (
            <span>{t(`recurring.declinedReason.${r.declined_reason}`)}</span>
          ) : null}
          {r.declined_reason_text ? <span>{r.declined_reason_text}</span> : null}
          {r.call_back_on ? (
            <span>{t("recurring.list.callBack", { date: formats.date(r.call_back_on) })}</span>
          ) : null}
        </div>
      ) : null}
      <div className="rec-card__foot">
        {r.mobile ? (
          <a className="rec-phone" href={telHref(r.mobile, countryCode)}>
            {formatDialNumber(r.mobile)}
          </a>
        ) : null}
        {r.call_id ? (
          <Link
            className="cmp-button-link"
            href={
              r.status === "declined" ? `/follow-ups/${r.call_id}` : `/recurring/calls/${r.call_id}`
            }
          >
            {t(r.status === "declined" ? "recurring.list.openCall" : "recurring.list.callNow")}
          </Link>
        ) : null}
      </div>
    </li>
  );
}

function Calls({
  branchId,
  initial,
  branches,
  countryCode,
  refresh,
}: {
  branchId: string;
  initial: CallList | null;
  branches: Option[];
  countryCode: string;
  refresh: ListActions["refreshCalls"];
}) {
  const [filters, setFilters] = useState({ mine: false, branchId });
  const { list, busy, failed, load } = useList(filters, initial, refresh);
  return (
    <>
      <div className="cmp-filters">
        <div className="cmp-filters__row">
          {branches.length > 1 ? (
            <Field label={t("recurring.fields.branch")}>
              <Select
                value={filters.branchId}
                onChange={(e) => setFilters((f) => ({ ...f, branchId: e.target.value }))}
                options={[
                  { value: "", label: t("recurring.list.allBranches") },
                  ...branches.map((b) => ({ value: b.id, label: b.name })),
                ]}
              />
            </Field>
          ) : null}
          <Toggle
            checked={filters.mine}
            label={t("recurring.calls.mine")}
            onChange={(mine) => setFilters((f) => ({ ...f, mine }))}
          />
          <ActionButton
            variant="secondary"
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            onAction={() => load(filters)}
          >
            {t("recurring.common.refresh")}
          </ActionButton>
        </div>
      </div>
      {failed ? (
        <p className="cmp-error" role="alert">
          {t("recurring.calls.failed")}
        </p>
      ) : null}
      {list && !list.rows.length ? <p className="cmp-empty">{t("recurring.calls.empty")}</p> : null}
      <ul className="cmp-cards" aria-busy={busy}>
        {(list?.rows ?? []).map((r) => (
          <CallCard key={r.id} row={r} countryCode={countryCode} />
        ))}
      </ul>
      {list && list.total > list.rows.length ? (
        <p className="cmp-muted">
          {t("recurring.calls.more", { shown: list.rows.length, total: list.total })}
        </p>
      ) : null}
    </>
  );
}

function CallCard({ row: r, countryCode }: { row: CallRow; countryCode: string }) {
  const formats = useFormats();
  const when = formats.dateTime(r.due_at);
  return (
    <li className="cmp-card">
      <div className="cmp-card__top">
        {r.href ? (
          <Link className="cmp-link cmp-card__number" href={r.href}>
            {r.name ?? t("recurring.common.noName")}
          </Link>
        ) : (
          <span className="cmp-card__number">{r.name ?? t("recurring.common.noName")}</span>
        )}
        <Badge tone={r.kind === "recurring_problem" ? "warn" : "neutral"} dot={false}>
          {t(`recurring.itemKind.${r.kind}`)}
        </Badge>
      </div>
      <div className="cmp-card__meta">
        <span className={r.is_overdue ? "rec-overdue" : undefined}>
          {t(r.is_overdue ? "recurring.calls.overdue" : "recurring.calls.due", { when })}
        </span>
        {r.for_on ? (
          <span>{t("recurring.calls.forOn", { date: formats.weekday(r.for_on) })}</span>
        ) : null}
        {r.workspace_name ? <span>{r.workspace_name}</span> : null}
        {r.branch_name ? <span>{r.branch_name}</span> : null}
        {r.owner_name ? <span>{t("recurring.calls.owner", { name: r.owner_name })}</span> : null}
        {r.note ? <span>{problemText(r.note)}</span> : null}
      </div>
      {r.mobile ? (
        <a className="rec-phone" href={telHref(r.mobile, countryCode)}>
          {formatDialNumber(r.mobile)}
        </a>
      ) : null}
    </li>
  );
}
