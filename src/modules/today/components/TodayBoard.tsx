"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Badge, Button, Card, Icon, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime } from "@/core/dates";
import { LiveTimer, ServerClock, useServerNow } from "@/modules/jobs/components/LiveTimer";
import { formatDay } from "@/modules/field/model";
import { formatMoney } from "@/modules/money/model";
import {
  DAY_COUNT_KEYS,
  STAGE_COUNT_KEYS,
  hasAnyTile,
  isLastSeen,
  newLeadsSince,
  sheetHref,
  workspaceHref,
  type CountKey,
  type Counts,
  type OutNowJob,
  type TodayBoard as Board,
} from "../model";

/** The home page panels and what they need (DL-2140). Left out, the board shows as before. */
export interface HomeExtras {
  panels: Panels;
  /** The board and the panels in one read; past days' order counts are passed back. */
  refresh: (input: {
    branchId: string | null;
    knownOrders: Panels["orders"];
  }) => Promise<{ board: Board; panels: Panels } | null>;
  lead: {
    canConfirm: boolean;
    canCancel: boolean;
    categories: CancelCategory[];
    actions: HomeLeadActions;
  };
}
import { OutNowMap, type MapPin } from "./OutNowMap";
import { HomePanels, type HomeLeadActions } from "./HomePanels";
import { ErrorList } from "@/modules/jobs/components/ErrorList";
import type { CancelCategory, JobsErrorKey } from "@/modules/jobs/model";
import type { HomePanels as Panels } from "../model";

const POLL_MS = 30_000;

/**
 * The Today board (Phase 1 section 12) on the workspace home. Pending leads come first and largest
 * (Ibrahim's requirement 3); then the day's stage counts, who is out now, the day's sales, cash in
 * hand and what waits for verification. Each tile shows only for the people section 12 names; the
 * database leaves the others out entirely. Tiles wrap onto the next row and never scroll sideways.
 */
export function TodayBoard({
  initialBoard,
  branchId,
  refresh,
  home,
}: {
  initialBoard: Board;
  branchId: string | null;
  refresh: (input: { branchId: string | null }) => Promise<Board | null>;
  home?: HomeExtras;
}) {
  const router = useRouter();
  const [board, setBoard] = useState(initialBoard);
  const [busy, setBusy] = useState(false);
  const [newLeads, setNewLeads] = useState(0);
  const [panels, setPanels] = useState(home?.panels ?? null);
  const panelsRef = useRef(panels);
  const asked = useRef(0);
  const [notice, setNotice] = useState<string | null>(null);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const lastPending = useRef({
    count: initialBoard.pending?.count ?? 0,
    newestAt: initialBoard.pending?.newest_at ?? null,
  });

  const reload = useCallback(async () => {
    const ticket = ++asked.current;
    setBusy(true);
    let next: Board | null;
    if (home) {
      const both = await home
        .refresh({ branchId, knownOrders: panelsRef.current?.orders ?? null })
        .catch(() => null);
      if (both && ticket === asked.current) {
        panelsRef.current = both.panels;
        setPanels(both.panels);
      }
      next = both?.board ?? null;
    } else {
      next = await refresh({ branchId }).catch(() => null);
    }
    if (ticket !== asked.current) return; // A newer refresh started: its answer wins.
    setBusy(false);
    if (!next) return;
    const seen = {
      count: next.pending?.count ?? 0,
      newestAt: next.pending?.newest_at ?? null,
    };
    const added = newLeadsSince(lastPending.current, seen);
    if (added > 0) setNewLeads((n) => n + added);
    lastPending.current = seen;
    setBoard(next);
  }, [refresh, branchId, home]);

  // Live: every 30 seconds while the tab is in view, and at once when it comes back into view.
  useEffect(() => {
    const id = window.setInterval(() => {
      if (document.visibilityState === "visible") void reload();
    }, POLL_MS);
    const onVisible = () => document.visibilityState === "visible" && void reload();
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      window.clearInterval(id);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [reload]);

  // The browser tab shows how many leads wait, so it is seen from any other tab.
  const waiting = board.pending?.count ?? 0;
  useEffect(() => {
    const base = document.title.replace(/^\(\d+\) /, "");
    document.title = waiting ? `(${waiting}) ${base}` : base;
  }, [waiting]);

  const go = (b: string | null) => router.push(b ? `/?b=${b}` : "/");
  const sheetBranch = branchId ?? board.branches[0]?.id ?? null;

  return (
    <ServerClock serverTime={board.server_time}>
      <div className="app-stack today">
        <PageHeader
          title={t("today.board.title")}
          breadcrumbs={[t("today.board.breadcrumb")]}
          meta={
            <span className="today-muted" suppressHydrationWarning>
              {formatDay(board.today, board.time_zone)} ·{" "}
              {t("today.board.updatedAt", {
                time: formatClockTime(new Date(board.server_time), board.time_zone),
              })}
            </span>
          }
          actions={
            <div className="today-actions">
              {/* The branch choice sits with the buttons, as in the prototype (DL-2013). */}
              {board.branches.length > 1 ? (
                <Select
                  className="today-branch"
                  aria-label={t("today.board.branch")}
                  value={branchId ?? ""}
                  onChange={(e) => go(e.target.value || null)}
                  options={[
                    { value: "", label: t("today.board.allBranches") },
                    ...board.branches.map((b) => ({ value: b.id, label: b.name })),
                  ]}
                />
              ) : null}
              <Button variant="secondary" onClick={() => void reload()} disabled={busy}>
                {busy ? t("today.board.refreshing") : t("today.board.refresh")}
              </Button>
              {board.can.stages && sheetBranch ? (
                <Link className="today-link-button" href={sheetHref(sheetBranch, null)}>
                  <Icon name="receipt" size={16} />
                  <span>{t("today.board.sheetLink")}</span>
                </Link>
              ) : null}
            </div>
          }
        />

        {newLeads > 0 ? (
          <div className="today-alert" role="alert">
            <Icon name="bell" size={20} />
            <span>{t("jobs.home.newLeadAlert", { count: newLeads })}</span>
            <Button variant="ghost" size="sm" onClick={() => setNewLeads(0)}>
              {t("jobs.home.dismiss")}
            </Button>
          </div>
        ) : null}

        {notice ? (
          <p className="jobs-notice" role="status">
            {notice}
          </p>
        ) : null}
        <ErrorList errors={errors} />

        {!hasAnyTile(board) && !panels?.workspaces ? (
          <p className="app-empty">{t("today.board.nothing")}</p>
        ) : null}

        {home && panels ? (
          <HomePanels
            board={board}
            panels={panels}
            branchId={branchId}
            lead={home.lead}
            onChanged={(message, errs) => {
              setErrors(errs ?? []);
              setNotice(message);
              void reload();
            }}
          />
        ) : null}

        {/* The per-workspace lead summary stays for people who see leads waiting but may not open
            a workspace board, so the home page shows them no lead rows (DL-2141). */}
        {board.pending && panels?.leads == null ? (
          <PendingTile pending={board.pending} branchId={branchId} />
        ) : null}
        {board.stages ? <StagesTile stages={board.stages} /> : null}

        <div className="today-grid">
          {board.out_now ? (
            <OutNowTile
              jobs={board.out_now}
              timeZone={board.time_zone}
              serverTime={board.server_time}
            />
          ) : null}
          {board.sales ? <SalesTile sales={board.sales} currency={board.currency} /> : null}
          {board.cash ? <CashTile cash={board.cash} currency={board.currency} /> : null}
          {board.ratings ? <RatingsTile ratings={board.ratings} /> : null}
          {board.verification ? (
            <VerificationTile verification={board.verification} branchId={branchId} />
          ) : null}
        </div>
      </div>
    </ServerClock>
  );
}

function PendingTile({
  pending,
  branchId,
}: {
  pending: NonNullable<Board["pending"]>;
  branchId: string | null;
}) {
  return (
    <section
      className="today-pending"
      data-waiting={pending.count > 0 ? "true" : undefined}
      aria-labelledby="today-pending-title"
    >
      <div className="today-pending__head">
        <h2 id="today-pending-title" className="today-pending__title">
          <Icon name="alert" size={20} />
          <span>{t("today.pending.title")}</span>
        </h2>
        <span className="today-pending__count">
          <span aria-hidden="true">{pending.count}</span>
          <span className="today-sr">{t("today.pending.count", { count: pending.count })}</span>
        </span>
        {pending.oldest_at ? (
          <LiveTimer
            since={pending.oldest_at}
            label={t("today.pending.oldest")}
            className="jobs-timer jobs-timer--big today-pending__timer"
          />
        ) : null}
      </div>
      {pending.workspaces.length === 0 ? (
        <p className="today-muted">{t("today.pending.none")}</p>
      ) : (
        <ul className="today-pending__list">
          {pending.workspaces.map((w) => (
            <li key={w.workspace_id} className="today-pending__row">
              <span className="today-pending__ws">{w.name}</span>
              <span className="today-pending__line">
                <span>{t("today.pending.workspaceLine", { count: w.count })}</span>
                <LiveTimer since={w.oldest_at} label={t("today.pending.oldest")} />
              </span>
              <Link className="today-link-button" href={workspaceHref(w.workspace_id, branchId)}>
                <span>{t("today.pending.open")}</span>
                <Icon name="chevronRight" size={16} />
              </Link>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function CountChips({ counts }: { counts: Counts }) {
  const keys: CountKey[] = [...STAGE_COUNT_KEYS, ...DAY_COUNT_KEYS];
  return (
    <dl className="today-counts">
      {keys.map((k) => (
        <div
          key={k}
          className="today-count"
          data-key={k}
          data-zero={counts[k] ? undefined : "true"}
        >
          <dt>{t(`today.stages.${k}`)}</dt>
          <dd>{counts[k] ?? 0}</dd>
        </div>
      ))}
    </dl>
  );
}

function StagesTile({ stages }: { stages: NonNullable<Board["stages"]> }) {
  const several = stages.branches.length > 1;
  return (
    <Card title={t("today.stages.title")} subtitle={t("today.stages.subtitle")}>
      <div className="today-stack">
        {several ? <h3 className="today-subhead">{t("today.stages.allBranches")}</h3> : null}
        <CountChips counts={stages.totals} />
        {several
          ? stages.branches.map((b) => (
              <div key={b.branch_id} className="today-stack">
                <h3 className="today-subhead">{b.branch_name}</h3>
                <CountChips counts={b.counts} />
              </div>
            ))
          : null}
      </div>
    </Card>
  );
}

function OutNowTile({
  jobs,
  timeZone,
  serverTime,
}: {
  jobs: OutNowJob[];
  timeZone: string;
  serverTime: string;
}) {
  const now = useServerNow();
  // The map only moves when a refresh brings new points, not on every tick of the clock.
  const pins: MapPin[] = useMemo(
    () =>
      jobs
        .filter((j) => j.point)
        .map((j) => ({
          id: j.id,
          latitude: Number(j.point!.latitude),
          longitude: Number(j.point!.longitude),
          title: [j.job_number, j.person_name].filter(Boolean).join(" · "),
          isLastSeen: isLastSeen(j.point!.recorded_at, Date.parse(serverTime)),
        })),
    [jobs, serverTime],
  );
  return (
    <section className="today-tile today-tile--wide" aria-label={t("today.outNow.title")}>
      <Card title={t("today.outNow.title")} subtitle={t("today.outNow.subtitle")}>
        {jobs.length === 0 ? (
          <p className="today-muted">{t("today.outNow.none")}</p>
        ) : (
          <div className="today-out">
            {pins.length ? <OutNowMap pins={pins} /> : null}
            <ul className="today-out__list">
              {jobs.map((j) => {
                const stale = j.point ? isLastSeen(j.point.recorded_at, now) : true;
                return (
                  <li key={j.id} className="today-out__item">
                    <div className="today-out__head">
                      <Link href={`/jobs/${j.id}`} className="today-number">
                        {j.job_number}
                      </Link>
                      <span className="today-out__name">
                        {j.is_number_pending
                          ? t("today.outNow.numberPending")
                          : (j.customer_name ?? "")}
                      </span>
                    </div>
                    <p className="today-muted today-out__meta">
                      {[j.person_name, j.workspace_name, j.branch_name].filter(Boolean).join(" · ")}
                    </p>
                    <div className="today-out__foot">
                      <LiveTimer since={j.entered_at} label={t("today.outNow.sinceEntry")} />
                      <LiveTimer since={j.stage_changed_at} label={t("today.outNow.inStage")} />
                      {j.point ? (
                        stale ? (
                          <Badge tone="warn" glyph={<Icon name="clock" size={12} />}>
                            <span suppressHydrationWarning>
                              {t("today.outNow.lastSeen", {
                                time: formatClockTime(new Date(j.point.recorded_at), timeZone),
                              })}
                            </span>
                          </Badge>
                        ) : (
                          <Badge tone="info" glyph={<Icon name="pin" size={12} />}>
                            {t("today.outNow.live")}
                          </Badge>
                        )
                      ) : (
                        <Badge tone="neutral" dot={false}>
                          {t("today.outNow.noPoint")}
                        </Badge>
                      )}
                    </div>
                  </li>
                );
              })}
            </ul>
            {jobs.length >= 200 ? (
              <p className="today-muted">{t("today.outNow.more", { count: jobs.length })}</p>
            ) : null}
          </div>
        )}
      </Card>
    </section>
  );
}

function SalesTile({ sales, currency }: { sales: NonNullable<Board["sales"]>; currency: string }) {
  return (
    <section className="today-tile">
      <Card title={t("today.sales.title")} subtitle={t("today.sales.subtitle")}>
        <div className="today-stack">
          <p className="today-big">{formatMoney(sales.total, currency)}</p>
          <p className="today-muted">{t("today.sales.jobs", { count: sales.jobs })}</p>
          {sales.workspaces.length === 0 ? (
            <p className="today-muted">{t("today.sales.none")}</p>
          ) : (
            <ul className="today-lines">
              {sales.workspaces.map((w) => (
                <li key={w.workspace_id} className="today-line">
                  <span>{w.name}</span>
                  <span className="today-figure">{formatMoney(w.total, currency)}</span>
                </li>
              ))}
            </ul>
          )}
        </div>
      </Card>
    </section>
  );
}

function CashTile({ cash, currency }: { cash: NonNullable<Board["cash"]>; currency: string }) {
  const more = cash.staff_count - cash.staff.length;
  return (
    <section className="today-tile">
      <Card
        title={t("today.cash.title")}
        subtitle={t("today.cash.subtitle")}
        actions={
          <Link className="today-text-link" href="/money/cash">
            {t("today.cash.open")}
          </Link>
        }
      >
        <div className="today-stack">
          <div className="today-pair">
            <div>
              <p className="today-muted">{t("today.cash.total")}</p>
              <p className="today-big">{formatMoney(cash.total, currency)}</p>
            </div>
            <div>
              <p className="today-muted">{t("today.cash.overdue")}</p>
              <p className="today-big" data-alert={cash.overdue > 0 ? "true" : undefined}>
                {formatMoney(cash.overdue, currency)}
              </p>
            </div>
          </div>
          {cash.staff.length === 0 ? (
            <p className="today-muted">{t("today.cash.none")}</p>
          ) : (
            <ul className="today-lines">
              {cash.staff.map((s) => (
                <li key={s.staff_id} className="today-line">
                  <span>
                    {s.name}
                    <span className="today-muted today-line__sub">{s.branch_name}</span>
                  </span>
                  <span className="today-figure">
                    {formatMoney(s.cash_in_hand, currency)}
                    {s.overdue > 0 ? (
                      <Badge tone="danger" glyph={<Icon name="clock" size={12} />}>
                        {formatMoney(s.overdue, currency)}
                      </Badge>
                    ) : null}
                  </span>
                </li>
              ))}
            </ul>
          )}
          {more > 0 ? <p className="today-muted">{t("today.cash.more", { count: more })}</p> : null}
          {cash.drivers_pending > 0 ? (
            <p className="today-line">
              <span>{t("today.cash.drivers")}</span>
              <span className="today-figure">{formatMoney(cash.drivers_pending, currency)}</span>
            </p>
          ) : null}
        </div>
      </Card>
    </section>
  );
}

function VerificationTile({
  verification,
  branchId,
}: {
  verification: NonNullable<Board["verification"]>;
  branchId: string | null;
}) {
  return (
    <section className="today-tile">
      <Card title={t("today.verification.title")} subtitle={t("today.verification.subtitle")}>
        <div className="today-stack">
          <p className="today-big">{verification.count}</p>
          {verification.workspaces.length === 0 ? (
            <p className="today-muted">{t("today.verification.none")}</p>
          ) : (
            <ul className="today-lines">
              {verification.workspaces.map((w) => (
                <li key={w.workspace_id} className="today-line">
                  <Link className="today-text-link" href={workspaceHref(w.workspace_id, branchId)}>
                    {w.name}
                  </Link>
                  <span className="today-figure">{w.count}</span>
                </li>
              ))}
            </ul>
          )}
        </div>
      </Card>
    </section>
  );
}

function RatingsTile({ ratings }: { ratings: NonNullable<Board["ratings"]> }) {
  return (
    <section className="today-tile">
      <Card
        title={t("today.ratings.title")}
        subtitle={t("today.ratings.subtitle")}
        actions={
          <Link className="today-text-link" href="/ratings">
            {t("today.ratings.open")}
          </Link>
        }
      >
        {ratings.count === 0 ? (
          <p className="today-muted">{t("today.ratings.none")}</p>
        ) : (
          <div className="today-stack">
            <div>
              <p className="today-muted">{t("today.ratings.average")}</p>
              <p className="today-big">
                {ratings.average === null ? "" : Number(ratings.average).toFixed(1)}{" "}
                <span className="today-muted today-unit">{t("today.ratings.outOf")}</span>
              </p>
            </div>
            <p className="today-muted">{t("today.ratings.count", { count: ratings.count })}</p>
            {ratings.low > 0 ? (
              <Badge tone="danger" glyph={<Icon name="alert" size={12} />}>
                {t("today.ratings.low", { count: ratings.low })}
              </Badge>
            ) : null}
          </div>
        )}
      </Card>
    </section>
  );
}
