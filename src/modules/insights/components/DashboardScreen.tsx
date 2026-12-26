"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import {
  ActionButton,
  Badge,
  Button,
  Card,
  Icon,
  Input,
  PageHeader,
  Select,
  StatTile,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { formatDay } from "@/modules/field/model";
import {
  compare,
  dashboardHref,
  dayKind,
  num,
  shiftDay,
  type Dashboard,
  type DashboardFigures,
  type DashboardGroup,
  type DashboardService,
} from "../model";
import { useSoftRefresh } from "@/core/shell/soft-refresh";
import { useFormats } from "@/core/regional/RegionalProvider";

const POLL_MS = 60_000;

/**
 * The dashboard (DL-350 to DL-359): one day's orders and recorded sales, of one location by
 * workspace, or of all locations side by side, each figure against the day before. Figures only:
 * nothing here changes an order, money or a customer. Phone first: one column of rows that wraps,
 * never a wide table, so nothing scrolls sideways at any width.
 */
export function DashboardScreen({
  initial,
  refresh,
}: {
  initial: Dashboard;
  refresh: (input: { day: string | null; branchId: string | null }) => Promise<Dashboard | null>;
}) {
  const formats = useFormats();
  const [board, setBoard] = useState(initial);
  // A new day or location re-reads the figures in place: the page keeps its scroll, the old
  // figures stay dimmed until the new ones arrive (standard 8.1 section 25.6).
  const [switching, setSwitching] = useState(false);
  const asked = useRef(0);

  const load = useCallback(
    async (day: string | null, branchId: string | null) => {
      const ticket = ++asked.current;
      const next = await refresh({ day, branchId }).catch(() => null);
      if (ticket !== asked.current) return; // A newer choice started: its answer wins.
      if (next) setBoard(next);
    },
    [refresh],
  );

  const reload = useCallback(
    () => load(board.day, board.branch_id),
    [load, board.day, board.branch_id],
  );

  // The top-bar Refresh re-reads the figures at once (standard 6.1 section 9.5).
  useSoftRefresh(reload);

  // Today's figures move during the day: reload every minute while the tab is in view.
  useEffect(() => {
    if (board.day !== board.today) return;
    const id = window.setInterval(() => {
      if (document.visibilityState === "visible") void reload();
    }, POLL_MS);
    return () => window.clearInterval(id);
  }, [reload, board.day, board.today]);

  const go = async (day: string | null, branchId: string | null) => {
    // The address follows the choice, without a new page. "All" is written as b=all, so it wins
    // over a branch picked in the top bar (DL-3460).
    window.history.pushState(null, "", dashboardHref(day, branchId ?? "all", board.today));
    setSwitching(true);
    try {
      await load(day, branchId);
    } finally {
      setSwitching(false);
    }
  };

  const kind = dayKind(board.day, board.today);
  const single = board.branch_id !== null;
  const branchName = board.branches.find((b) => b.id === board.branch_id)?.name ?? "";
  const fmt = (v: number | string) => formats.money(v, board.currency);

  return (
    <div className="app-stack insights" aria-busy={switching || undefined}>
      <PageHeader
        title={t("insights.dashboard.title")}
        breadcrumbs={[t("insights.dashboard.breadcrumb")]}
        meta={
          <span className="insights-muted" suppressHydrationWarning>
            {t("insights.dashboard.updatedAt", {
              time: formats.time(board.server_time, { seconds: true }),
            })}
          </span>
        }
        actions={
          <ActionButton
            variant="secondary"
            onAction={reload}
            busyLabel={t("insights.dashboard.refreshing")}
            doneLabel={false}
          >
            {t("insights.dashboard.refresh")}
          </ActionButton>
        }
      />

      <section className="insights-filters">
        {board.branches.length > 1 ? (
          <Field label={t("insights.dashboard.location")}>
            <Select
              value={board.branch_id ?? ""}
              onChange={(e) => void go(board.day, e.target.value || null)}
              options={[
                ...(board.can_compare
                  ? [{ value: "", label: t("insights.dashboard.allLocations") }]
                  : []),
                ...board.branches.map((b) => ({ value: b.id, label: b.name })),
              ]}
            />
          </Field>
        ) : null}
        <div className="insights-day">
          <span className="insights-day__label">{t("insights.dashboard.day")}</span>
          <div className="insights-seg" role="group" aria-label={t("insights.dashboard.day")}>
            <button
              type="button"
              className="insights-seg__item"
              aria-pressed={kind === "today"}
              onClick={() => void go(null, board.branch_id)}
            >
              {t("insights.dashboard.today")}
            </button>
            <button
              type="button"
              className="insights-seg__item"
              aria-pressed={kind === "yesterday"}
              onClick={() => void go(shiftDay(board.today, -1), board.branch_id)}
            >
              {t("insights.dashboard.yesterday")}
            </button>
          </div>
          <div className="insights-day__pick">
            <Button
              variant="ghost"
              size="sm"
              title={t("insights.dashboard.previousDay")}
              icon={
                <span className="insights-flip">
                  <Icon name="chevronRight" size={16} />
                </span>
              }
              onClick={() => void go(shiftDay(board.day, -1), board.branch_id)}
            />
            <Input
              type="date"
              aria-label={t("insights.dashboard.chooseDay")}
              value={board.day}
              max={board.today}
              onChange={(e) => {
                const v = e.target.value;
                if (v) void go(v, board.branch_id);
              }}
            />
            <Button
              variant="ghost"
              size="sm"
              title={t("insights.dashboard.nextDay")}
              icon={<Icon name="chevronRight" size={16} />}
              disabled={board.day >= board.today}
              onClick={() => void go(shiftDay(board.day, 1), board.branch_id)}
            />
          </div>
        </div>
        <p className="insights-muted" suppressHydrationWarning>
          {t("insights.dashboard.showing", { day: formatDay(board.day, board.time_zone) })}
          {single ? ` · ${branchName}` : ` · ${t("insights.dashboard.allLocations")}`}
          {" · "}
          {t("insights.dashboard.comparedWith", {
            day: formatDay(board.previous_day, board.time_zone),
          })}
        </p>
      </section>

      {/* Old figures stay, dimmed, until the new day or location arrives (section 25.6). */}
      <div className="app-stack hd-live" data-refreshing={switching ? "true" : undefined}>
        {board.groups.map((g) => (
          <GroupBlock
            key={g.type_label}
            group={g}
            single={single}
            showLabel={board.groups.length > 1}
            fmt={fmt}
            openBranch={(id) => void go(board.day, id)}
          />
        ))}

        {single && board.services ? (
          <ServicesCard services={board.services} truncated={board.services_truncated} fmt={fmt} />
        ) : null}
      </div>
    </div>
  );
}

/** "+12.5% vs day before", "-₹300.00 vs day before (nothing the day before)", or "Same". */
function changeText(now: number | string, before: number | string, money?: (v: number) => string) {
  const c = compare(now, before);
  if (c.direction === "flat") return { text: t("insights.dashboard.same"), direction: c.direction };
  const sign = c.difference > 0 ? "+" : "-";
  const amount = money ? money(Math.abs(c.difference)) : String(Math.abs(c.difference));
  const change = c.percent === null ? `${sign}${amount}` : `${sign}${Math.abs(c.percent)}%`;
  return {
    text:
      c.percent === null
        ? t("insights.dashboard.vsBeforeNoPercent", { change })
        : t("insights.dashboard.vsBefore", { change }),
    direction: c.direction,
  };
}

function Tiles({ f, fmt }: { f: DashboardFigures; fmt: (v: number | string) => string }) {
  const rev = changeText(f.sales, f.prev_sales, (v) => fmt(v));
  const ord = changeText(f.orders, f.prev_orders);
  return (
    <div className="insights-tiles">
      <StatTile
        label={t("insights.dashboard.revenue")}
        value={fmt(f.sales)}
        delta={{ value: rev.text, direction: rev.direction }}
        caption={t("insights.dashboard.revenueHint")}
      />
      <StatTile
        label={t("insights.dashboard.orders")}
        value={String(num(f.orders))}
        delta={{ value: ord.text, direction: ord.direction }}
        caption={t("insights.dashboard.ordersHint")}
      />
      <StatTile
        label={t("insights.dashboard.completed")}
        value={String(num(f.completed))}
        caption={t("insights.dashboard.cancelledLine", { count: num(f.cancelled) })}
      />
    </div>
  );
}

function GroupBlock({
  group,
  single,
  showLabel,
  fmt,
  openBranch,
}: {
  group: DashboardGroup;
  single: boolean;
  showLabel: boolean;
  fmt: (v: number | string) => string;
  openBranch: (id: string) => void;
}) {
  return (
    <section className="insights-group" aria-label={group.type_label}>
      {showLabel ? (
        <h2 className="insights-group__title">
          {t("insights.dashboard.typeTotal", { type: group.type_label })}
        </h2>
      ) : null}
      <Tiles f={group.totals} fmt={fmt} />
      <div className="insights-grid">
        {!single ? (
          <Card
            title={
              showLabel
                ? t("insights.dashboard.byBranchType", { type: group.type_label })
                : t("insights.dashboard.byBranch")
            }
          >
            <FigureRows
              rows={group.branches}
              fmt={fmt}
              onOpen={openBranch}
              openLabel={t("insights.dashboard.open")}
            />
          </Card>
        ) : null}
        <Card
          title={
            single
              ? t("insights.dashboard.byWorkspace")
              : t("insights.dashboard.byWorkspaceAll", { type: group.type_label })
          }
        >
          <FigureRows rows={group.workspaces} fmt={fmt} />
        </Card>
      </div>
    </section>
  );
}

/** One row per location or workspace: name, revenue with a bar, change, orders and completed. */
function FigureRows({
  rows,
  fmt,
  onOpen,
  openLabel,
}: {
  rows: Array<DashboardFigures & { id: string; name: string }>;
  fmt: (v: number | string) => string;
  onOpen?: (id: string) => void;
  openLabel?: string;
}) {
  const shown = rows.filter(
    (r) =>
      num(r.sales) ||
      num(r.orders) ||
      num(r.completed) ||
      num(r.cancelled) ||
      num(r.prev_sales) ||
      num(r.prev_orders) ||
      onOpen,
  );
  if (shown.length === 0)
    return <p className="insights-muted">{t("insights.dashboard.noFigures")}</p>;
  const max = Math.max(...shown.map((r) => num(r.sales)), 0);
  return (
    <ul className="insights-rows">
      {shown.map((r) => {
        const ch = changeText(r.sales, r.prev_sales, (v) => fmt(v));
        const width = max > 0 ? Math.max(2, Math.round((num(r.sales) / max) * 100)) : 0;
        return (
          <li key={r.id} className="insights-row">
            <div className="insights-row__top">
              <span className="insights-row__name">{r.name}</span>
              <span className="insights-row__value">{fmt(r.sales)}</span>
            </div>
            <div className="insights-bar" aria-hidden="true">
              <span className="insights-bar__fill" style={{ width: `${width}%` }} />
            </div>
            <div className="insights-row__meta">
              <span className="insights-change" data-direction={ch.direction}>
                {ch.text}
              </span>
              <span>
                {t("insights.dashboard.ordersCount", { count: num(r.orders) })}
                {" · "}
                {t("insights.dashboard.completedCount", { count: num(r.completed) })}
                {num(r.cancelled)
                  ? ` · ${t("insights.dashboard.cancelledLine", { count: num(r.cancelled) })}`
                  : ""}
              </span>
              {onOpen ? (
                <Button variant="ghost" size="sm" onClick={() => onOpen(r.id)}>
                  {openLabel}
                </Button>
              ) : null}
            </div>
          </li>
        );
      })}
    </ul>
  );
}

const STATUS_TONE = { open: "info", completed: "brand", cancelled: "neutral" } as const;

function ServicesCard({
  services,
  truncated,
  fmt,
}: {
  services: DashboardService[];
  truncated?: boolean;
  fmt: (v: number | string) => string;
}) {
  return (
    <Card title={t("insights.dashboard.services")} subtitle={t("insights.dashboard.servicesHint")}>
      {services.length === 0 ? (
        <p className="insights-muted">{t("insights.dashboard.noServices")}</p>
      ) : (
        <ul className="insights-services">
          {services.map((s) => (
            <li key={s.id} className="insights-service">
              <div className="insights-service__top">
                <span className="insights-service__number">{s.job_number}</span>
                <Badge tone={STATUS_TONE[s.status]}>
                  {t(`insights.dashboard.status.${s.status}`)}
                </Badge>
              </div>
              <div className="insights-service__meta">
                <span>{s.workspace_name}</span>
                {s.stage_name && s.status === "open" ? <span>{s.stage_name}</span> : null}
                {s.requested_window ? (
                  <span>{t("insights.dashboard.window", { window: s.requested_window })}</span>
                ) : null}
                <span className="insights-service__amount">
                  {s.sales !== null ? fmt(s.sales) : t("insights.dashboard.notCompleted")}
                </span>
              </div>
            </li>
          ))}
        </ul>
      )}
      {truncated ? <p className="insights-muted">{t("insights.dashboard.servicesCut")}</p> : null}
    </Card>
  );
}
