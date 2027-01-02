"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { ActionButton, Badge, Icon, PageHeader, Select, toast } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { LiveTimer, ServerClock, useServerNow } from "@/modules/jobs/components/LiveTimer";
import {
  ATTENTION_KEYS,
  STAGE_COUNT_KEYS,
  busyStages,
  hasAnyTile,
  initials,
  isLastSeen,
  newLeadsSince,
  openTotal,
  sheetHref,
  workspaceHref,
  type OutNowJob,
  type TodayBoard as Board,
} from "../model";

/** The home page panels and what they need (DL-2140). Left out, the board shows as before. */
export interface HomeExtras {
  panels: Panels;
  /** This morning's briefing, for who gets one. */
  briefing?: Briefing | null;
  /** The board and the panels in one read; past days' order counts are passed back. */
  refresh: (input: {
    branchId: string | null;
    knownOrders: Panels["orders"];
  }) => Promise<{ board: Board; panels: Panels; briefing?: Briefing | null } | null>;
  lead: {
    canConfirm: boolean;
    canCancel: boolean;
    categories: CancelCategory[];
    actions: HomeLeadActions;
  };
}
import { OutNowMap, type MapPin } from "./OutNowMap";
import { BriefingCard } from "@/modules/briefing/components/BriefingCard";
import type { Briefing } from "@/modules/briefing/model";
import { HomePanels, PanelHead, type HomeLeadActions } from "./HomePanels";
import type { CancelCategory } from "@/modules/jobs/model";
import type { HomePanels as Panels } from "../model";
import { useSoftRefresh } from "@/core/shell/soft-refresh";

const POLL_MS = 30_000;

/** "All" is written as b=all, so it wins over a branch picked in the top bar (DL-3460). */
const addressOf = (branch: string | null) => `/?b=${branch ?? "all"}`;

/**
 * The Today board (Phase 1 section 12) on the workspace home. Pending leads come first and largest
 * (Ibrahim's requirement 3); then the day's stage counts, who is out now, the day's sales, cash in
 * hand and what waits for verification. Each tile shows only for the people section 12 names; the
 * database leaves the others out entirely. Tiles wrap onto the next row and never scroll sideways.
 */
export function TodayBoard({
  initialBoard,
  branchId,
  locations: open = initialBoard.branches,
  refresh,
  home,
}: {
  initialBoard: Board;
  branchId: string | null;
  /** Every location to choose from; a board of one location names only that one. */
  locations?: Board["branches"];
  refresh: (input: { branchId: string | null }) => Promise<Board | null>;
  home?: HomeExtras;
}) {
  const formats = useFormats();
  // A closed location opened from an old link is still named, so the choice never reads "All" while
  // the figures are one location's.
  const closed = initialBoard.branches.filter(
    (b) => b.id === branchId && !open.some((o) => o.id === b.id),
  );
  const locations = [...open, ...closed];
  // The branch shown. Changing it re-reads the board in place: the page keeps its scroll and only
  // the figures change (standard 8.1 section 25.6).
  const [branch, setBranch] = useState(branchId);
  const branchRef = useRef(branchId);
  // Whose figures the board shows: the branch of the last answer, not of the last choice.
  const shownRef = useRef(branchId);
  const [switching, setSwitching] = useState(false);
  const [board, setBoard] = useState(initialBoard);
  const [newLeads, setNewLeads] = useState(0);
  const [panels, setPanels] = useState(home?.panels ?? null);
  const panelsRef = useRef(panels);
  const [briefing, setBriefing] = useState(home?.briefing ?? null);
  const asked = useRef(0);
  const lastPending = useRef({
    count: initialBoard.pending?.count ?? 0,
    newestAt: initialBoard.pending?.newest_at ?? null,
  });

  const reload = useCallback(async (): Promise<boolean> => {
    const ticket = ++asked.current;
    const branchId = branchRef.current;
    let next: Board | null;
    if (home) {
      const both = await home
        .refresh({ branchId, knownOrders: panelsRef.current?.orders ?? null })
        .catch(() => null);
      if (both && ticket === asked.current) {
        panelsRef.current = both.panels;
        setPanels(both.panels);
        setBriefing(both.briefing ?? null);
      }
      next = both?.board ?? null;
    } else {
      next = await refresh({ branchId }).catch(() => null);
    }
    if (ticket !== asked.current) return true; // A newer refresh started: its answer wins.
    if (!next) {
      // The figures stay those of the branch before, so the choice and the address go back to it: one
      // branch's figures never stand under another's name (DL-6232).
      if (branchId !== shownRef.current) {
        branchRef.current = shownRef.current;
        setBranch(shownRef.current);
        window.history.replaceState(null, "", addressOf(shownRef.current));
        toast.error(t("today.board.notSwitched"));
      }
      return false;
    }
    shownRef.current = branchId;
    const seen = {
      count: next.pending?.count ?? 0,
      newestAt: next.pending?.newest_at ?? null,
    };
    const added = newLeadsSince(lastPending.current, seen);
    if (added > 0) setNewLeads((n) => n + added);
    lastPending.current = seen;
    setBoard(next);
    return true;
  }, [refresh, home]);

  const switchTo = useCallback(
    async (b: string | null) => {
      branchRef.current = b;
      setBranch(b);
      setSwitching(true);
      try {
        await reload();
      } finally {
        setSwitching(false);
      }
    },
    [reload],
  );
  const go = (b: string | null) => {
    // The address follows the choice (so a reload or a shared link shows the same branch) without
    // a new page.
    window.history.pushState(null, "", addressOf(b));
    void switchTo(b);
  };
  // Back and Forward walk through these choices: the figures follow the address (DL-6232).
  useEffect(() => {
    const onMove = () => {
      if (window.location.pathname !== "/") return;
      const named = new URLSearchParams(window.location.search).get("b");
      const next = named === "all" ? null : (named ?? branchId);
      if (next !== branchRef.current) void switchTo(next);
    };
    window.addEventListener("popstate", onMove);
    return () => window.removeEventListener("popstate", onMove);
  }, [branchId, switchTo]);
  const reloadNow = async () => {
    if (!(await reload())) toast.error(t("today.board.notRead"));
  };

  // New leads float over the page until closed; they never push the board down (section 25.2).
  const newLeadsToast = useRef<number | null>(null);
  useEffect(() => {
    if (newLeadsToast.current !== null) toast.dismiss(newLeadsToast.current);
    newLeadsToast.current =
      newLeads > 0
        ? toast.info(t("jobs.home.newLeadAlert", { count: newLeads }), {
            duration: 0,
            onClose: () => setNewLeads(0),
          })
        : null;
  }, [newLeads]);
  useEffect(
    () => () => {
      if (newLeadsToast.current !== null) toast.dismiss(newLeadsToast.current);
    },
    [],
  );

  // The top-bar Refresh re-reads the board at once (standard 6.1 section 9.5).
  useSoftRefresh(reload);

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

  const sheetBranch = branch ?? board.branches[0]?.id ?? null;
  const stagesPanel = board.stages ? (
    <StagesPanel stages={board.stages} showLocs={branch === null} />
  ) : null;
  const outNowPanel = board.out_now ? (
    <OutNowTile
      jobs={board.out_now}
      serverTime={board.server_time}
      sheet={board.can.stages && sheetBranch ? sheetHref(sheetBranch, null) : null}
    />
  ) : null;

  return (
    <ServerClock serverTime={board.server_time}>
      <div className="app-stack today">
        <PageHeader
          title={t("today.board.title")}
          breadcrumbs={[t("today.board.breadcrumb")]}
          meta={
            <span className="today-muted" suppressHydrationWarning>
              {formats.day(board.today)} ·{" "}
              {t("today.board.updatedAt", {
                time: formats.time(board.server_time, { seconds: true }),
              })}
            </span>
          }
          actions={
            <div className="today-actions">
              {/* The branch choice sits with the buttons, as in the prototype (DL-2013). */}
              {locations.length > 1 ? (
                <Select
                  className="today-branch"
                  aria-label={t("today.board.branch")}
                  value={branch ?? ""}
                  onChange={(e) => go(e.target.value || null)}
                  options={[
                    { value: "", label: t("today.board.allBranches") },
                    ...locations.map((b) => ({ value: b.id, label: b.name })),
                  ]}
                />
              ) : null}
              <ActionButton
                variant="secondary"
                onAction={reloadNow}
                busyLabel={t("today.board.refreshing")}
                doneLabel={false}
              >
                {t("today.board.refresh")}
              </ActionButton>
              {board.can.stages && sheetBranch ? (
                <Link className="today-link-button" href={sheetHref(sheetBranch, null)}>
                  <Icon name="receipt" size={16} />
                  <span>{t("today.board.sheetLink")}</span>
                </Link>
              ) : null}
            </div>
          }
        />

        {/* While another branch loads, the old figures stay, dimmed (section 25.6). */}
        <div className="app-stack hd-live" data-refreshing={switching ? "true" : undefined}>
          {!hasAnyTile(board) && !panels?.workspaces ? (
            <p className="app-empty">{t("today.board.nothing")}</p>
          ) : null}

          {/* One page, read top to bottom by urgency (DL-3010..3014): what waits for a call, what is
            late, the day's figures, what is open by stage and by workspace, who is out now, then
            the day's money, ratings and checks. */}
          {home && panels ? (
            <HomePanels
              board={board}
              panels={panels}
              branchId={branch}
              lead={home.lead}
              stages={stagesPanel}
              outNow={outNowPanel}
              briefing={briefing ? <BriefingCard briefing={briefing} branchId={branch} /> : null}
              onChanged={(message, errs) => {
                // Results float over the page (section 25.2); errors stay until closed.
                if (errs?.length) toast.error(errs.map((e) => t(`jobs.errors.${e}`)).join(" "));
                else if (message) toast.success(message);
                void reload();
              }}
            />
          ) : (
            <>
              {board.pending ? <PendingTile pending={board.pending} branchId={branch} /> : null}
              {stagesPanel || outNowPanel ? (
                <div className="today-home__grid today-home__grid--main">
                  {stagesPanel}
                  {outNowPanel}
                </div>
              ) : null}
            </>
          )}

          {/* The per-workspace lead summary stays for people who see leads waiting but may not open
            a workspace board, so the home page shows them no lead rows (DL-2141). */}
          {home && panels && board.pending && panels.leads == null ? (
            <PendingTile pending={board.pending} branchId={branch} />
          ) : null}

          {board.sales || board.cash || board.ratings || board.verification ? (
            <div className="today-home__grid today-home__grid--four">
              {board.sales ? <SalesTile sales={board.sales} currency={board.currency} /> : null}
              {board.cash ? <CashTile cash={board.cash} currency={board.currency} /> : null}
              {board.ratings ? <RatingsTile ratings={board.ratings} /> : null}
              {board.verification ? (
                <VerificationTile verification={board.verification} branchId={branch} />
              ) : null}
            </div>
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

/**
 * The day by stage (DL-3010, DL-3011): one strip of the open stages for the chosen scope, zero
 * stages quiet; what was completed and cancelled today beside the title; counts that need a look
 * (number pending, on hold, deferred) as plain flags; and, for all of a person's {locs}, one short
 * row each that opens that {loc}'s Today. Replaces ten tiles repeated per {loc}.
 */
function StagesPanel({
  stages,
  showLocs,
}: {
  stages: NonNullable<Board["stages"]>;
  showLocs: boolean;
}) {
  const totals = stages.totals;
  const open = openTotal(totals);
  const most = Math.max(1, ...STAGE_COUNT_KEYS.map((k) => totals[k] ?? 0));
  const flags = ATTENTION_KEYS.filter((k) => (totals[k] ?? 0) > 0);
  const locs = showLocs && stages.branches.length > 1 ? stages.branches : [];
  return (
    <section className="today-home__panel today-flow" aria-labelledby="today-flow-title">
      <PanelHead
        id="today-flow-title"
        title={t("today.stages.title")}
        pill={{ text: t("today.stages.open", { count: open }), tone: open ? "green" : "plain" }}
        aside={
          <span className="today-flow__done">
            <span>
              <b>{totals.completed_today ?? 0}</b> {t("today.stages.completedShort")}
            </span>
            <span>
              <b>{totals.cancelled_today ?? 0}</b> {t("today.stages.cancelledShort")}
            </span>
          </span>
        }
      />
      <div className="today-home__body today-flow__body">
        <ol className="today-flow__strip" aria-label={t("today.stages.stripLabel")}>
          {STAGE_COUNT_KEYS.map((k) => {
            const n = totals[k] ?? 0;
            return (
              <li
                key={k}
                className="today-flow__stage"
                data-key={k}
                data-zero={n ? undefined : "true"}
              >
                <span className="today-flow__label">{t(`today.stages.${k}`)}</span>
                <b className="today-flow__count">{n}</b>
                <span className="today-home__meter" aria-hidden="true">
                  <i style={{ width: `${(n / most) * 100}%` }} />
                </span>
              </li>
            );
          })}
        </ol>
        {flags.length ? (
          <p className="today-flow__flags">
            <span className="today-flow__flags-label">{t("today.stages.attention")}</span>
            {flags.map((k) => (
              <span
                key={k}
                className="today-home__pill"
                data-tone={k === "number_pending" ? "red" : "amber"}
              >
                {t(`today.stages.${k}`)} · {totals[k]}
              </span>
            ))}
          </p>
        ) : null}
        {locs.length ? (
          <div className="today-flow__locs">
            <h3 className="today-flow__locs-title">{t("today.stages.byLoc")}</h3>
            <ul className="today-home__rows">
              {locs.map((b) => {
                const busy = busyStages(b.counts);
                const n = openTotal(b.counts);
                return (
                  <li key={b.branch_id}>
                    <Link href={`/?b=${b.branch_id}`} className="today-home__row">
                      <span className="today-home__row-main">
                        <b className="today-home__row-name">
                          <span className="today-sr">{t("today.stages.showOnly")} </span>
                          {b.branch_name}
                        </b>
                        <span className="today-home__row-meta">
                          {busy.length
                            ? busy
                                .map((x) => `${t(`today.stages.${x.key}`)} ${x.count}`)
                                .join(" · ")
                            : t("today.stages.nothingOpen")}
                        </span>
                      </span>
                      <span className="today-home__row-end">
                        <b className="today-home__num">{n}</b>
                        <span className="today-home__row-meta">
                          {t("today.stages.doneLine", {
                            completed: b.counts.completed_today ?? 0,
                            cancelled: b.counts.cancelled_today ?? 0,
                          })}
                        </span>
                      </span>
                      <Icon name="chevronRight" size={16} />
                    </Link>
                  </li>
                );
              })}
            </ul>
          </div>
        ) : null}
      </div>
    </section>
  );
}

function OutNowTile({
  jobs,
  serverTime,
  sheet,
}: {
  jobs: OutNowJob[];
  serverTime: string;
  sheet: string | null;
}) {
  const formats = useFormats();
  const now = useServerNow();
  const people = new Set(jobs.map((j) => j.person_name).filter(Boolean)).size;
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
    <section className="today-home__panel today-outnow" aria-labelledby="today-outnow-title">
      <PanelHead
        id="today-outnow-title"
        title={t("today.outNow.title")}
        dot={jobs.length ? "live" : undefined}
        pill={
          jobs.length
            ? { text: t("today.outNow.summary", { jobs: jobs.length, people }), tone: "green" }
            : undefined
        }
        aside={
          sheet ? (
            <Link className="today-home__text-link" href={sheet}>
              {t("today.board.sheetLink")}
            </Link>
          ) : null
        }
      />
      <div className="today-home__body today-home__body--rows">
        {jobs.length === 0 ? (
          <p className="today-home__empty">{t("today.outNow.none")}</p>
        ) : (
          <div className="today-out">
            {pins.length ? <OutNowMap pins={pins} /> : null}
            <ul className="today-home__rows today-outnow__list">
              {jobs.map((j) => {
                const stale = j.point ? isLastSeen(j.point.recorded_at, now) : true;
                const name = j.is_number_pending
                  ? t("today.outNow.numberPending")
                  : (j.customer_name ?? "");
                return (
                  <li key={j.id}>
                    <Link href={`/jobs/${j.id}`} className="today-home__row today-outnow__row">
                      <span
                        className="today-home__avatar today-home__avatar--sm"
                        aria-hidden="true"
                      >
                        {initials(j.person_name ?? j.job_number)}
                      </span>
                      <span className="today-home__row-main">
                        <span className="today-outnow__line">
                          <b className="today-number">{j.job_number}</b>
                          <b className="today-home__row-name">{name}</b>
                        </span>
                        <span className="today-home__row-meta">
                          {[j.person_name, j.stage_name, j.workspace_name, j.branch_name]
                            .filter(Boolean)
                            .join(" · ")}
                        </span>
                        <span className="today-outnow__timers">
                          <LiveTimer since={j.entered_at} label={t("today.outNow.sinceEntry")} />
                          <LiveTimer since={j.stage_changed_at} label={t("today.outNow.inStage")} />
                        </span>
                      </span>
                      <span className="today-home__row-end">
                        {j.point ? (
                          stale ? (
                            <span className="today-home__pill" data-tone="amber">
                              <span suppressHydrationWarning>
                                {t("today.outNow.lastSeen", {
                                  time: formats.time(j.point.recorded_at),
                                })}
                              </span>
                            </span>
                          ) : (
                            <span className="today-home__pill" data-tone="green">
                              {t("today.outNow.live")}
                            </span>
                          )
                        ) : (
                          <span className="today-home__pill">{t("today.outNow.noPoint")}</span>
                        )}
                      </span>
                    </Link>
                  </li>
                );
              })}
            </ul>
            {jobs.length >= 200 ? (
              <p className="today-home__empty">{t("today.outNow.more", { count: jobs.length })}</p>
            ) : null}
          </div>
        )}
      </div>
    </section>
  );
}

function SmallPanel({
  id,
  title,
  sub,
  link,
  children,
}: {
  id: string;
  title: string;
  sub: string;
  link?: { href: string; text: string };
  children: React.ReactNode;
}) {
  return (
    <section className="today-home__panel today-small" aria-labelledby={id}>
      <PanelHead
        id={id}
        title={title}
        aside={
          link ? (
            <Link className="today-home__text-link" href={link.href}>
              {link.text}
            </Link>
          ) : null
        }
      />
      <div className="today-home__body today-small__body">
        <p className="today-home__sub today-small__sub">{sub}</p>
        {children}
      </div>
    </section>
  );
}

function SalesTile({ sales, currency }: { sales: NonNullable<Board["sales"]>; currency: string }) {
  const formats = useFormats();
  return (
    <SmallPanel id="today-sales" title={t("today.sales.title")} sub={t("today.sales.subtitle")}>
      <p className="today-small__big">{formats.money(sales.total, currency)}</p>
      <p className="today-home__sub">{t("today.sales.jobs", { count: sales.jobs })}</p>
      {sales.workspaces.length === 0 ? (
        <p className="today-home__sub">{t("today.sales.none")}</p>
      ) : (
        <ul className="today-lines">
          {sales.workspaces.map((w) => (
            <li key={w.workspace_id} className="today-line">
              <span>{w.name}</span>
              <span className="today-figure">{formats.money(w.total, currency)}</span>
            </li>
          ))}
        </ul>
      )}
    </SmallPanel>
  );
}

function CashTile({ cash, currency }: { cash: NonNullable<Board["cash"]>; currency: string }) {
  const formats = useFormats();
  const more = cash.staff_count - cash.staff.length;
  return (
    <SmallPanel
      id="today-cash"
      title={t("today.cash.title")}
      sub={t("today.cash.subtitle")}
      link={{ href: "/money/cash", text: t("today.cash.open") }}
    >
      <div className="today-pair">
        <div>
          <p className="today-home__sub">{t("today.cash.total")}</p>
          <p className="today-small__big">{formats.money(cash.total, currency)}</p>
        </div>
        <div>
          <p className="today-home__sub">{t("today.cash.overdue")}</p>
          <p className="today-small__big" data-alert={cash.overdue > 0 ? "true" : undefined}>
            {formats.money(cash.overdue, currency)}
          </p>
        </div>
      </div>
      {cash.staff.length === 0 ? (
        <p className="today-home__sub">{t("today.cash.none")}</p>
      ) : (
        <ul className="today-lines">
          {cash.staff.map((s) => (
            <li key={s.staff_id} className="today-line">
              <span>
                {s.name}
                <span className="today-muted today-line__sub">{s.branch_name}</span>
              </span>
              <span className="today-figure">
                {formats.money(s.cash_in_hand, currency)}
                {s.overdue > 0 ? (
                  <Badge tone="danger" glyph={<Icon name="clock" size={12} />}>
                    {formats.money(s.overdue, currency)}
                  </Badge>
                ) : null}
              </span>
            </li>
          ))}
        </ul>
      )}
      {more > 0 ? <p className="today-home__sub">{t("today.cash.more", { count: more })}</p> : null}
      {cash.drivers_pending > 0 ? (
        <p className="today-line">
          <span>{t("today.cash.drivers")}</span>
          <span className="today-figure">{formats.money(cash.drivers_pending, currency)}</span>
        </p>
      ) : null}
    </SmallPanel>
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
    <SmallPanel
      id="today-verification"
      title={t("today.verification.title")}
      sub={t("today.verification.subtitle")}
    >
      <p className="today-small__big" data-alert={verification.count > 0 ? "true" : undefined}>
        {verification.count}
      </p>
      {verification.workspaces.length === 0 ? (
        <p className="today-home__sub">{t("today.verification.none")}</p>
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
    </SmallPanel>
  );
}

function RatingsTile({ ratings }: { ratings: NonNullable<Board["ratings"]> }) {
  return (
    <SmallPanel
      id="today-ratings"
      title={t("today.ratings.title")}
      sub={t("today.ratings.subtitle")}
      link={{ href: "/ratings", text: t("today.ratings.open") }}
    >
      {ratings.count === 0 ? (
        <p className="today-home__sub">{t("today.ratings.none")}</p>
      ) : (
        <>
          <p className="today-small__big">
            {ratings.average === null ? "" : Number(ratings.average).toFixed(1)}{" "}
            <span className="today-muted today-unit">{t("today.ratings.outOf")}</span>
          </p>
          <p className="today-home__sub">{t("today.ratings.count", { count: ratings.count })}</p>
          {ratings.low > 0 ? (
            <Badge tone="danger" glyph={<Icon name="alert" size={12} />}>
              {t("today.ratings.low", { count: ratings.low })}
            </Badge>
          ) : null}
        </>
      )}
    </SmallPanel>
  );
}
