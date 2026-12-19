"use client";

import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import { ActionButton, Input, PageHeader, Select, Tabs, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { LIST_VIEWS, waitedText, type ComplaintList, type ListView, type Option } from "../model";
import { EscalationBadge, PriorityBadge, StatusBadge } from "./ComplaintBadges";
import "./complaints.css";

export interface ListFilters {
  view: ListView;
  mine: boolean;
  q: string;
  branchId: string;
}

/** "5 min", "3 h 20 min", "2 d 4 h" in the language file. */
export function waitedLabel(fromIso: string, nowMs: number): string {
  const w = waitedText(fromIso, nowMs);
  return t(`complaints.list.waited.${w.key}`, { n: w.n, m: w.m ?? 0 });
}

/**
 * The complaint list: Open (Open, In progress and Reopened), Resolved, Closed, or all. High priority
 * first. Search by number, customer or job number. "Assigned to me" is a toggle, never a tick-box.
 */
export function ComplaintsListScreen({
  initial,
  filters: start,
  canCreate,
  branches,
  refresh,
}: {
  initial: ComplaintList;
  filters: ListFilters;
  canCreate: boolean;
  branches: Option[];
  refresh: (f: ListFilters) => Promise<ComplaintList | null>;
}) {
  const [filters, setFilters] = useState(start);
  const [list, setList] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  const seq = useRef(0);

  const load = useCallback(
    async (f: ListFilters) => {
      const mine = ++seq.current;
      setBusy(true);
      const next = await refresh(f);
      if (mine !== seq.current) return;
      setBusy(false);
      setFailed(next === null);
      if (next) setList(next);
    },
    [refresh],
  );

  // The search box waits for a pause in typing; everything else loads at once.
  const first = useRef(true);
  useEffect(() => {
    if (first.current) {
      first.current = false;
      return;
    }
    const id = setTimeout(() => void load(filters), 250);
    return () => clearTimeout(id);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [filters]);

  const set = (patch: Partial<ListFilters>) => setFilters((f) => ({ ...f, ...patch }));
  const now = Date.parse(list.server_time);
  const empty = list.items.length === 0;

  return (
    <div className="cmp">
      <PageHeader
        title={t("complaints.list.title")}
        breadcrumbs={[t("complaints.nav.group")]}
        actions={
          <>
            <ActionButton
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              variant="secondary"
              disabled={busy}
              onAction={() => load(filters)}
            >
              {t("complaints.list.refresh")}
            </ActionButton>
            {canCreate ? (
              <Link className="cmp-button-link cmp-button-link--primary" href="/complaints/new">
                {t("complaints.list.new")}
              </Link>
            ) : null}
          </>
        }
        tabs={
          <Tabs
            items={LIST_VIEWS.map((v) => ({ id: v, label: t(`complaints.list.views.${v}`) }))}
            value={filters.view}
            onChange={(id) => set({ view: id as ListView })}
          />
        }
      />
      <div className="cmp-filters">
        <div className="cmp-filters__row">
          <Field label={t("complaints.list.search")}>
            <Input
              type="search"
              value={filters.q}
              maxLength={80}
              placeholder={t("complaints.list.searchHint")}
              onChange={(e) => set({ q: e.target.value })}
            />
          </Field>
          {branches.length > 1 ? (
            <Field label={t("complaints.fields.branch")}>
              <Select
                value={filters.branchId}
                onChange={(e) => set({ branchId: e.target.value })}
                options={[
                  { value: "", label: t("complaints.list.allBranches") },
                  ...branches.map((b) => ({ value: b.id, label: b.name })),
                ]}
              />
            </Field>
          ) : null}
          <Toggle
            checked={filters.mine}
            label={t("complaints.list.mine")}
            stateWords={[t("complaints.list.yes"), t("complaints.list.no")]}
            onChange={(on) => set({ mine: on })}
          />
        </div>
      </div>
      {failed ? (
        <p className="cmp-error" role="alert">
          {t("complaints.list.failed")}
        </p>
      ) : null}
      {empty ? (
        <p className="cmp-empty">{t("complaints.list.empty")}</p>
      ) : (
        <ul className="cmp-cards" aria-busy={busy}>
          {list.items.map((c) => (
            <li
              key={c.id}
              className="cmp-card"
              data-priority={c.priority}
              data-escalated={Boolean(c.escalated_to_bm_at)}
            >
              <div className="cmp-card__top">
                <Link className="cmp-link cmp-card__number" href={`/complaints/${c.id}`}>
                  {c.complaint_number}
                </Link>
                <StatusBadge status={c.status} />
                <PriorityBadge priority={c.priority} />
                <EscalationBadge complaint={c} />
              </div>
              <div className="cmp-card__meta">
                <span>{c.customer_name ?? t("complaints.list.customerHidden")}</span>
                {c.category ? <span>{c.category}</span> : null}
                {c.job_number ? <span>{c.job_number}</span> : null}
                <span>
                  {t("complaints.list.assignedTo", {
                    name: c.assigned_name ?? t("complaints.list.someone"),
                  })}
                </span>
                <span>
                  {t("complaints.list.waitedFor", { time: waitedLabel(c.created_at, now) })}
                </span>
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
