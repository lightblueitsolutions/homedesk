"use client";
import { readOrSay } from "@/core/ui/no-connection";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { ActionButton, Badge, Input, PageHeader, RowToggle, Select, toast } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import { Segmented } from "@/modules/customers/components/Segmented";
import { formatDialNumber } from "@/modules/jobs/model";
import {
  DUE_FILTERS,
  LEAD_SOURCES,
  MAX_ASSIGN,
  MAX_UNANSWERED,
  STATUS_FILTERS,
  isOpen,
  type DueFilter,
  type Lead,
  type LeadList,
  type LeadsResult,
  type Option,
  type StatusFilter,
} from "../model";

export interface ListFilters {
  view: "mine" | "all";
  status: StatusFilter;
  due: DueFilter;
  q: string;
  branchId: string;
  ownerId: string;
  source: string;
  offset?: number;
}

/** The list that can be downloaded, for the location and the person chosen here (DL-6422, DL-6424). */
function downloadHref(f: ListFilters): string {
  const q = new URLSearchParams({ period: "all" });
  if (f.branchId) q.set("b", f.branchId);
  if (f.ownerId) q.set("p", f.ownerId);
  return `/reports/leads_list?${q}`;
}

/** A lead's status as a short badge. */
export function StatusBadge({ lead }: { lead: Pick<Lead, "status"> }) {
  const tone =
    lead.status === "converted"
      ? "brand"
      : lead.status === "new"
        ? "info"
        : lead.status === "follow_up"
          ? "warn"
          : "neutral";
  return <Badge tone={tone}>{t(`leads.status.${lead.status}`)}</Badge>;
}

/** "Already a customer — last job on …" (section 4.2). */
export function CustomerNote({ lead }: { lead: Pick<Lead, "customer"> }) {
  const formats = useFormats();
  if (!lead.customer) return null;
  return (
    <p className="leads-note">
      {lead.customer.last_job_at
        ? t("leads.note.alreadyCustomer", { date: formats.date(lead.customer.last_job_at) })
        : t("leads.note.alreadyCustomerNoJob")}
    </p>
  );
}

/**
 * My leads (own leads, by next call date) and All leads (BM and OW: every lead of their branches,
 * with filters, and giving leads to someone else). Phase 2 section 4.1. One column of cards that
 * wraps at any width, never a wide table.
 */
export function LeadsListScreen({
  initial,
  filters: start,
  canAdd,
  canImport,
  canDownload = false,
  branches,
  owners,
  refresh,
  assign,
}: {
  initial: LeadList;
  filters: ListFilters;
  canAdd: boolean;
  canImport: boolean;
  /** May take the list of leads out of HomeDesk (DL-6422). */
  canDownload?: boolean;
  branches: Option[];
  /** All leads: people the leads can be given to (in the chosen branch). */
  owners: Option[];
  refresh: (f: ListFilters) => Promise<LeadList | null>;
  assign?: WithKey<
    (input: { leadIds: string[]; ownerId: string }) => Promise<LeadsResult<{ changed: number }>>
  >;
}) {
  const formats = useFormats();
  const router = useRouter();
  const all = start.view === "all";
  const [filters, setFilters] = useState<ListFilters>(start);
  const [list, setList] = useState<LeadList>(initial);
  const [busy, setBusy] = useState(false);
  const [chosen, setChosen] = useState<string[]>([]);
  const [giveTo, setGiveTo] = useState("");
  const first = useRef(true);
  const asked = useRef(0);
  // When the list was read: "overdue" is decided against it, not on every render.
  const [readAt, setReadAt] = useState(() => Date.now());

  // The old rows stay, dimmed, while a filter or search is read again; only the newest answer is
  // shown when the filters change quickly (standard 8.1 section 25.6).
  const load = async (f: ListFilters, more = false) => {
    const ticket = ++asked.current;
    setBusy(true);
    const next = await readOrSay(refresh({ ...f, offset: more ? list.rows.length : 0 }));
    if (ticket !== asked.current) return;
    setBusy(false);
    if (!next) return;
    setReadAt(Date.now());
    setList(more ? { ...next, rows: [...list.rows, ...next.rows] } : next);
    if (!more) setChosen([]);
  };

  // Filters other than the search box reload at once; the search waits for a pause in typing.
  useEffect(() => {
    if (first.current) {
      first.current = false;
      return;
    }
    const id = window.setTimeout(() => void load(filters), filters.q ? 350 : 0);
    return () => window.clearTimeout(id);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [filters]);

  const set = (patch: Partial<ListFilters>) => setFilters((f) => ({ ...f, ...patch }));
  const openRows = list.rows.filter((r) => isOpen(r.status));
  const toggle = (id: string, on: boolean) =>
    setChosen((c) => (on ? [...c, id].slice(0, MAX_ASSIGN) : c.filter((x) => x !== id)));

  const give = async () => {
    if (!assign || !giveTo || !chosen.length) return;
    const r = await keyedAnswer(
      assign,
      "LeadsListScreen.assign",
    )({ leadIds: chosen, ownerId: giveTo });
    // The result floats over the page and never pushes the list down (section 25.2).
    if (!r.ok) return void toast.error(r.errors.map((e) => t(`leads.errors.${e}`)).join(" "));
    toast.success(t("leads.list.assigned", { n: r.data.changed }));
    await load(filters);
  };

  return (
    <div className="leads">
      <PageHeader
        title={all ? t("leads.all.title") : t("leads.mine.title")}
        actions={
          <div className="leads-head-actions">
            {canAdd ? (
              <Link className="leads-button-link hd-focusable" href="/leads/new">
                {t("leads.list.add")}
              </Link>
            ) : null}
            {canImport ? (
              <Link className="leads-button-link hd-focusable" href="/leads/import">
                {t("leads.list.import")}
              </Link>
            ) : null}
            {canDownload ? (
              <Link className="leads-button-link hd-focusable" href={downloadHref(filters)}>
                {t("leads.list.download")}
              </Link>
            ) : null}
            <Link className="leads-link" href="/follow-ups">
              {t("leads.list.followUps")}
            </Link>
          </div>
        }
      />

      <section className="leads-filters" aria-label={t("leads.list.filters")}>
        <Segmented
          label={t("leads.list.statusFilter")}
          value={filters.status}
          options={STATUS_FILTERS.map((s) => ({ value: s, label: t(`leads.filters.status.${s}`) }))}
          onChange={(status) => set({ status })}
        />
        <Segmented
          label={t("leads.list.dueFilter")}
          value={filters.due}
          options={DUE_FILTERS.map((d) => ({ value: d, label: t(`leads.filters.due.${d}`) }))}
          onChange={(due) => set({ due })}
        />
        <Field label={t("leads.list.search")}>
          <Input
            type="search"
            value={filters.q}
            maxLength={60}
            placeholder={t("leads.list.searchHint")}
            onChange={(e) => set({ q: e.target.value })}
          />
        </Field>
        {all ? (
          <div className="leads-filters__row">
            {branches.length > 1 ? (
              <Field label={t("leads.fields.branch")}>
                <Select
                  value={filters.branchId}
                  onChange={(e) => set({ branchId: e.target.value })}
                  options={[
                    { value: "", label: t("leads.list.allBranches") },
                    ...branches.map((b) => ({ value: b.id, label: b.name })),
                  ]}
                />
              </Field>
            ) : null}
            <Field label={t("leads.fields.owner")}>
              <Select
                value={filters.ownerId}
                onChange={(e) => set({ ownerId: e.target.value })}
                options={[
                  { value: "", label: t("leads.list.everyone") },
                  ...owners.map((o) => ({ value: o.id, label: o.name })),
                ]}
              />
            </Field>
            <Field label={t("leads.fields.source")}>
              <Select
                value={filters.source}
                onChange={(e) => set({ source: e.target.value })}
                options={[
                  { value: "", label: t("leads.list.anySource") },
                  ...LEAD_SOURCES.map((s) => ({ value: s, label: t(`leads.sources.${s}`) })),
                ]}
              />
            </Field>
          </div>
        ) : null}
      </section>

      {all && assign && openRows.length ? (
        <section className="leads-assign" aria-label={t("leads.list.assignTitle")}>
          <p className="leads-muted">{t("leads.list.chosen", { n: chosen.length })}</p>
          <div className="leads-assign__row">
            <Field label={t("leads.list.giveTo")}>
              <Select
                value={giveTo}
                onChange={(e) => setGiveTo(e.target.value)}
                options={[
                  { value: "", label: t("leads.list.choosePerson") },
                  ...owners.map((o) => ({ value: o.id, label: o.name })),
                ]}
              />
            </Field>
            <ActionButton
              variant="secondary"
              disabled={busy || !giveTo || !chosen.length}
              onAction={give}
              doneLabel={false}
            >
              {t("leads.list.assign")}
            </ActionButton>
          </div>
        </section>
      ) : null}

      <p className="leads-muted" aria-live="polite">
        {busy ? t("leads.common.loading") : t("leads.list.count", { n: list.total })}
      </p>

      {list.rows.length === 0 ? (
        <p className="leads-empty">{all ? t("leads.all.empty") : t("leads.mine.empty")}</p>
      ) : (
        <ul
          className="leads-cards hd-live"
          data-refreshing={busy ? "true" : undefined}
          aria-busy={busy || undefined}
        >
          {list.rows.map((lead) => {
            const overdue =
              isOpen(lead.status) &&
              new Date(lead.next_call_at ?? lead.created_at).getTime() < readAt;
            return (
              <li key={lead.id} className="leads-card" data-overdue={overdue ? "true" : undefined}>
                {all && assign && isOpen(lead.status) ? (
                  <div className="leads-card__pick">
                    <RowToggle
                      checked={chosen.includes(lead.id)}
                      onChange={(on) => toggle(lead.id, on)}
                      rowLabel={t("leads.list.pick", {
                        name: lead.name ?? formatDialNumber(lead.mobile ?? ""),
                      })}
                    />
                  </div>
                ) : null}
                <button
                  type="button"
                  className="leads-card__main hd-focusable"
                  onClick={() => router.push(`/leads/${lead.id}`)}
                >
                  <span className="leads-card__top">
                    <span className="leads-card__name">{lead.name ?? t("leads.list.noName")}</span>
                    <StatusBadge lead={lead} />
                  </span>
                  <span className="leads-card__mobile">
                    {lead.mobile ? formatDialNumber(lead.mobile) : t("leads.list.numberRemoved")}
                  </span>
                  <span className="leads-card__meta">
                    {isOpen(lead.status) ? (
                      <span className={overdue ? "leads-overdue" : undefined}>
                        {t("leads.list.nextCall", {
                          when: formats.dateTime(lead.next_call_at ?? lead.created_at),
                        })}
                      </span>
                    ) : null}
                    {lead.unanswered_attempts > 0 && isOpen(lead.status) ? (
                      <span>
                        {t("leads.list.attempts", {
                          n: lead.unanswered_attempts,
                          max: MAX_UNANSWERED,
                        })}
                      </span>
                    ) : null}
                    {lead.workspace_name ? <span>{lead.workspace_name}</span> : null}
                    <span>{lead.campaign_name ?? t(`leads.sources.${lead.source}`)}</span>
                    {all ? (
                      <span>{t("leads.list.owner", { name: lead.owner_name ?? "" })}</span>
                    ) : null}
                  </span>
                  {lead.customer ? (
                    <span className="leads-card__customer">{t("leads.note.short")}</span>
                  ) : null}
                </button>
              </li>
            );
          })}
        </ul>
      )}
      {list.rows.length < list.total ? (
        <div className="leads-actions">
          <ActionButton
            variant="secondary"
            onAction={() => load(filters, true)}
            busyLabel={t("leads.common.loading")}
            doneLabel={false}
          >
            {t("leads.list.more")}
          </ActionButton>
        </div>
      ) : null}
    </div>
  );
}
