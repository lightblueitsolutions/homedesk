"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { Icon } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { useServerNow } from "@/modules/jobs/components/LiveTimer";
import {
  PendingLeadCard,
  type PendingLeadActions,
} from "@/modules/jobs/components/PendingLeadCard";
import type { CancelCategory, JobsErrorKey } from "@/modules/jobs/model";
import { formatMoney } from "@/modules/money/model";
import {
  fieldPeople,
  initials,
  onTimePercent,
  overdueMs,
  sheetHref,
  sparkPath,
  workspaceHref,
  type HomePanels as Panels,
  type TodayBoard as Board,
} from "../model";

export interface HomeLeadActions extends PendingLeadActions {
  confirm: WithKey<
    (
      jobId: string,
    ) => Promise<{ ok: true; data: undefined } | { ok: false; errors: JobsErrorKey[] }>
  >;
}

/**
 * The home page of the approved prototype (Ibrahim chose the full layout, 4 Dec 2026, DL-2140):
 * pending leads beside what is delayed now, four figures for the day, then open orders per
 * workspace, field staff out now and the latest announcements. Every panel shows only what the
 * person may already see; a panel with nothing they may see is left out, not shown empty.
 */
export function HomePanels({
  board,
  panels,
  branchId,
  lead,
  onChanged,
}: {
  board: Board;
  panels: Panels;
  branchId: string | null;
  lead: {
    canConfirm: boolean;
    canCancel: boolean;
    categories: CancelCategory[];
    actions: HomeLeadActions;
  };
  onChanged: (notice: string | null, errors?: JobsErrorKey[]) => void;
}) {
  const showLeads = panels.leads !== null && (board.pending !== null || panels.leads.length > 0);
  const showTop = showLeads || panels.delayed !== null;
  const sheetBranch = branchId ?? board.branches[0]?.id ?? null;
  return (
    <div className="today-home">
      {showTop ? (
        <div className="today-home__grid today-home__grid--main">
          {showLeads ? (
            <LeadsPanel panels={panels} board={board} lead={lead} onChanged={onChanged} />
          ) : null}
          {panels.delayed !== null ? (
            <DelayedPanel jobs={panels.delayed} branchId={branchId} />
          ) : null}
        </div>
      ) : null}
      <Figures board={board} panels={panels} />
      <div className="today-home__grid today-home__grid--three">
        {panels.workspaces !== null ? (
          <WorkspacesPanel workspaces={panels.workspaces} branchId={branchId} />
        ) : null}
        {board.out_now !== null ? (
          <FieldPanel
            jobs={board.out_now}
            sheet={board.can.stages && sheetBranch ? sheetHref(sheetBranch, null) : null}
          />
        ) : null}
        {panels.announcements !== null ? (
          <AnnouncementsPanel list={panels.announcements} timeZone={board.time_zone} />
        ) : null}
      </div>
    </div>
  );
}

function PanelHead({
  title,
  id,
  dot,
  pill,
  aside,
}: {
  title: string;
  id: string;
  dot?: "live" | "alert";
  pill?: { text: string; tone: "green" | "red" | "plain" };
  aside?: React.ReactNode;
}) {
  return (
    <div className="today-home__head">
      {dot ? <span className="today-home__dot" data-tone={dot} aria-hidden="true" /> : null}
      <h2 id={id} className="today-home__title">
        {title}
      </h2>
      {pill ? (
        <span className="today-home__pill" data-tone={pill.tone}>
          {pill.text}
        </span>
      ) : null}
      <span className="today-home__spacer" />
      {aside}
    </div>
  );
}

function LeadsPanel({
  panels,
  board,
  lead,
  onChanged,
}: {
  panels: Panels;
  board: Board;
  lead: {
    canConfirm: boolean;
    canCancel: boolean;
    categories: CancelCategory[];
    actions: HomeLeadActions;
  };
  onChanged: (notice: string | null, errors?: JobsErrorKey[]) => void;
}) {
  const leads = panels.leads ?? [];
  const autoCancel = panels.autoCancelAt ? clockOf(panels.autoCancelAt) : null;
  const actions = lead.actions;
  return (
    <section
      className="today-home__panel today-home__leads"
      data-waiting={leads.length > 0 ? "true" : undefined}
      aria-labelledby="today-home-leads"
    >
      <PanelHead
        id="today-home-leads"
        title={t("today.pending.title")}
        dot="live"
        pill={{ text: t("today.pending.count", { count: leads.length }), tone: "green" }}
        aside={
          <span className="today-home__sub">
            {autoCancel
              ? t("today.home.leadsOrderAutoCancel", { time: autoCancel })
              : t("today.home.leadsOrder")}
          </span>
        }
      />
      <div className="today-home__body">
        {leads.length === 0 ? (
          <p className="today-home__empty">{t("today.home.leadsNone")}</p>
        ) : (
          // The board's own lead chips (DL-2120), styled as on the workspace home.
          <div className="jobs-home">
            <ol className="jobs-pending__list today-home__lead-list">
              {leads.map((l, i) => (
                <PendingLeadCard
                  key={l.job.id}
                  job={l.job}
                  rank={i + 1}
                  workspaceName={l.workspace_name}
                  timeZone={board.time_zone}
                  countryCode={panels.countryCode}
                  canConfirm={lead.canConfirm}
                  canCancel={lead.canCancel}
                  categories={lead.categories}
                  onConfirm={() => {
                    void keyed(actions.confirm)(l.job.id).then((r) =>
                      r.ok
                        ? onChanged(t("jobs.home.confirmed", { number: l.job.job_number }))
                        : onChanged(null, r.errors),
                    );
                  }}
                  onChanged={(message) => onChanged(message)}
                  actions={actions}
                />
              ))}
            </ol>
          </div>
        )}
      </div>
    </section>
  );
}

function DelayedPanel({
  jobs,
  branchId,
}: {
  jobs: NonNullable<Panels["delayed"]>;
  branchId: string | null;
}) {
  const now = useServerNow();
  const first = jobs[0];
  return (
    <section className="today-home__panel" aria-labelledby="today-home-delayed">
      <PanelHead
        id="today-home-delayed"
        title={t("today.home.delayedTitle")}
        dot="alert"
        pill={{ text: String(jobs.length), tone: jobs.length ? "red" : "plain" }}
        aside={
          first ? (
            <Link
              className="today-home__text-link"
              href={workspaceHref(first.workspace_id, branchId)}
            >
              <span>{t("today.home.openBoard")}</span>
              <Icon name="chevronRight" size={16} />
            </Link>
          ) : null
        }
      />
      <div className="today-home__body today-home__body--rows">
        {jobs.length === 0 ? (
          <p className="today-home__empty">{t("today.home.delayedNone")}</p>
        ) : (
          <ul className="today-home__rows">
            {jobs.slice(0, 5).map((j) => {
              const name = j.is_number_pending
                ? t("today.outNow.numberPending")
                : (j.customer_name ?? j.job_number);
              return (
                <li key={j.id}>
                  <Link href={`/jobs/${j.id}`} className="today-home__row">
                    <span className="today-home__avatar" aria-hidden="true">
                      {initials(name)}
                    </span>
                    <span className="today-home__row-main">
                      <b className="today-home__row-name">{name}</b>
                      <span className="today-home__row-meta">
                        {[j.job_number, j.stage_name, j.workspace_name].filter(Boolean).join(" · ")}
                      </span>
                    </span>
                    <span className="today-home__row-end">
                      <b className="today-home__late" suppressHydrationWarning>
                        {t("today.home.lateBy", { time: shortSpan(overdueMs(j, now)) })}
                      </b>
                      <span className="today-home__row-meta">
                        {t("today.home.limit", { minutes: j.delay_limit_minutes ?? 0 })}
                      </span>
                    </span>
                    <Icon name="chevronRight" size={16} />
                  </Link>
                </li>
              );
            })}
          </ul>
        )}
        {jobs.length > 5 ? (
          <p className="today-home__empty">
            {t("today.home.delayedMore", { count: jobs.length - 5 })}
          </p>
        ) : null}
      </div>
    </section>
  );
}

function Figures({ board, panels }: { board: Board; panels: Panels }) {
  const orders = panels.orders;
  const today = orders?.[orders.length - 1]?.count ?? 0;
  const lastWeek = orders?.[0]?.count ?? 0;
  const diff = today - lastWeek;
  const onTime = panels.workspaces ? onTimePercent(panels.workspaces) : null;
  const open = panels.workspaces?.reduce((n, w) => n + w.open, 0) ?? 0;
  const late = panels.delayed?.length ?? 0;
  const weekday = orders
    ? new Intl.DateTimeFormat("en-GB", { weekday: "long", timeZone: "UTC" }).format(
        new Date(`${orders[0]!.day}T12:00:00Z`),
      )
    : "";
  const tiles = [
    orders ? (
      <Figure
        key="orders"
        label={t("today.home.ordersToday")}
        value={String(today)}
        note={
          diff === 0
            ? t("today.home.ordersSame", { day: weekday })
            : t(diff > 0 ? "today.home.ordersUp" : "today.home.ordersDown", {
                count: Math.abs(diff),
                day: weekday,
              })
        }
        tone={diff > 0 ? "up" : diff < 0 ? "down" : undefined}
        viz={<Spark values={orders.map((d) => d.count)} label={t("today.home.ordersTrend")} />}
      />
    ) : null,
    panels.workspaces ? (
      <Figure
        key="ontime"
        label={t("today.home.onTime")}
        value={onTime === null ? "–" : String(onTime)}
        unit={onTime === null ? undefined : "%"}
        note={
          onTime === null
            ? t("today.home.onTimeNone")
            : t("today.home.onTimeNote", { count: open - late, open })
        }
        viz={<Meter percent={onTime ?? 0} />}
      />
    ) : null,
    panels.delayed ? (
      <Figure
        key="delayed"
        label={t("today.home.delayedTitle")}
        value={String(late)}
        unit={t("today.home.ordersUnit")}
        note={late ? t("today.home.delayedCall") : t("today.home.delayedNone")}
        tone={late ? "down" : undefined}
        alert={late > 0}
        viz={<Meter percent={open ? (late / open) * 100 : 0} tone="danger" />}
      />
    ) : null,
    board.cash ? (
      <Figure
        key="cash"
        label={t("today.home.cashWithStaff")}
        value={formatMoney(board.cash.total, board.currency)}
        note={
          board.cash.overdue > 0
            ? t("today.home.cashOverdue", {
                amount: formatMoney(board.cash.overdue, board.currency),
              })
            : t("today.home.cashPeople", { count: board.cash.staff_count })
        }
        tone={board.cash.overdue > 0 ? "down" : undefined}
        href="/money/cash"
        viz={
          board.cash.staff.length ? (
            <span className="today-home__avatars" aria-hidden="true">
              {board.cash.staff.slice(0, 4).map((s) => (
                <span key={s.staff_id} className="today-home__avatar today-home__avatar--sm">
                  {initials(s.name)}
                </span>
              ))}
            </span>
          ) : null
        }
      />
    ) : null,
  ].filter(Boolean);
  if (!tiles.length) return null;
  return (
    <div className="today-home__figures" data-count={tiles.length}>
      {tiles}
    </div>
  );
}

function Figure({
  label,
  value,
  unit,
  note,
  tone,
  alert,
  href,
  viz,
}: {
  label: string;
  value: string;
  unit?: string;
  note: string;
  tone?: "up" | "down";
  alert?: boolean;
  href?: string;
  viz: React.ReactNode;
}) {
  const body = (
    <>
      <span className="today-home__fig-label">{label}</span>
      <span className="today-home__fig-value" data-alert={alert ? "true" : undefined}>
        {value}
        {unit ? <small>{unit}</small> : null}
      </span>
      <span className="today-home__fig-note" data-tone={tone}>
        {note}
      </span>
      {viz}
    </>
  );
  return href ? (
    <Link className="today-home__panel today-home__figure" href={href}>
      {body}
    </Link>
  ) : (
    <div className="today-home__panel today-home__figure">{body}</div>
  );
}

function Spark({ values, label }: { values: number[]; label: string }) {
  const d = sparkPath(values);
  if (!d) return null;
  return (
    <svg
      className="today-home__spark"
      viewBox="0 0 120 30"
      preserveAspectRatio="none"
      role="img"
      aria-label={`${label}: ${values.join(", ")}`}
    >
      <path className="today-home__spark-area" d={`${d} L120 30 L0 30Z`} />
      <path className="today-home__spark-line" d={d} />
    </svg>
  );
}

function Meter({ percent, tone }: { percent: number; tone?: "danger" }) {
  const w = Math.max(0, Math.min(100, percent));
  return (
    <span className="today-home__meter" data-tone={tone} aria-hidden="true">
      <i style={{ width: `${w}%` }} />
    </span>
  );
}

function WorkspacesPanel({
  workspaces,
  branchId,
}: {
  workspaces: NonNullable<Panels["workspaces"]>;
  branchId: string | null;
}) {
  const most = Math.max(1, ...workspaces.map((w) => w.open));
  return (
    <section className="today-home__panel" aria-labelledby="today-home-ws">
      <PanelHead
        id="today-home-ws"
        title={t("today.home.workspacesTitle")}
        aside={<span className="today-home__sub">{t("today.home.workspacesSub")}</span>}
      />
      <div className="today-home__body today-home__body--rows">
        {workspaces.length === 0 ? (
          <p className="today-home__empty">{t("today.home.workspacesNone")}</p>
        ) : (
          <ul className="today-home__rows">
            {workspaces.map((w, i) => (
              <li key={w.id}>
                <Link
                  href={workspaceHref(w.id, branchId)}
                  className="today-home__row today-home__ws"
                >
                  <span className="today-home__row-main">
                    <span className="today-home__ws-line">
                      <b className="today-home__row-name">{w.name}</b>
                      {w.delayed ? (
                        <span className="today-home__pill" data-tone="red">
                          {t("today.home.workspaceDelayed", { count: w.delayed })}
                        </span>
                      ) : null}
                      <span className="today-home__spacer" />
                      <b className="today-home__num">{w.open}</b>
                    </span>
                    <span
                      className="today-home__meter"
                      aria-hidden="true"
                      style={{ "--today-delay": `${i * 120}ms` } as React.CSSProperties}
                    >
                      <i style={{ width: `${(w.open / most) * 100}%` }} />
                    </span>
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </div>
    </section>
  );
}

function FieldPanel({
  jobs,
  sheet,
}: {
  jobs: NonNullable<Board["out_now"]>;
  sheet: string | null;
}) {
  const now = useServerNow();
  const people = fieldPeople(jobs, now);
  return (
    <section className="today-home__panel" aria-labelledby="today-home-field">
      <PanelHead
        id="today-home-field"
        title={t("today.home.fieldTitle")}
        aside={
          sheet ? (
            <Link className="today-home__text-link" href={sheet}>
              {t("today.board.sheetLink")}
            </Link>
          ) : null
        }
      />
      <div className="today-home__body today-home__body--rows">
        {people.length === 0 ? (
          <p className="today-home__empty">{t("today.home.fieldNone")}</p>
        ) : (
          <ul className="today-home__rows">
            {people.slice(0, 6).map((p) => (
              <li key={p.name}>
                <Link href={`/jobs/${p.latest.id}`} className="today-home__row">
                  <span className="today-home__avatar today-home__avatar--sm" aria-hidden="true">
                    {initials(p.name)}
                  </span>
                  <span className="today-home__row-main">
                    <b className="today-home__row-name">{p.name}</b>
                    <span className="today-home__row-meta">
                      {[p.latest.stage_name, p.latest.workspace_name].filter(Boolean).join(" · ")}
                    </span>
                  </span>
                  <span
                    className="today-home__pill"
                    data-tone={p.isLastSeen ? "amber" : "green"}
                    title={p.isLastSeen ? t("today.home.fieldStale") : t("today.outNow.live")}
                  >
                    {t("today.home.fieldJobs", { count: p.jobs })}
                    <span className="today-sr">
                      {" "}
                      {p.isLastSeen ? t("today.home.fieldStale") : t("today.outNow.live")}
                    </span>
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        )}
        {people.length > 6 ? (
          <p className="today-home__empty">
            {t("today.home.fieldMore", { count: people.length - 6 })}
          </p>
        ) : null}
      </div>
    </section>
  );
}

function AnnouncementsPanel({
  list,
  timeZone,
}: {
  list: NonNullable<Panels["announcements"]>;
  timeZone: string;
}) {
  return (
    <section className="today-home__panel" aria-labelledby="today-home-ann">
      <PanelHead
        id="today-home-ann"
        title={t("today.home.announcementsTitle")}
        aside={
          <Link className="today-home__text-link" href="/announcements">
            {t("today.home.announcementsAll")}
          </Link>
        }
      />
      <div className="today-home__body today-home__body--blocks">
        {list.length === 0 ? (
          <p className="today-home__empty">{t("today.home.announcementsNone")}</p>
        ) : (
          list.map((a) => (
            <Link
              key={a.id}
              href="/announcements"
              className="today-home__block"
              data-new={a.isRead ? undefined : "true"}
            >
              <span className="today-home__block-top">
                {a.isRead ? null : (
                  <span className="today-home__pill" data-tone="green">
                    {t("today.home.announcementNew")}
                  </span>
                )}
                <span className="today-home__row-meta" suppressHydrationWarning>
                  {formatShortDate(new Date(a.showFrom), timeZone)} ·{" "}
                  {formatClockTime(new Date(a.showFrom), timeZone).replace(/:\d{2} /, " ")}
                </span>
              </span>
              <b className="today-home__row-name">{a.title}</b>
            </Link>
          ))
        )}
      </div>
    </section>
  );
}

/** "03:00:00" → "3:00 AM". */
function clockOf(hms: string): string {
  const [h = 0, m = 0] = hms.split(":").map(Number);
  const hour = h % 12 || 12;
  return `${hour}:${String(m).padStart(2, "0")} ${h < 12 ? "AM" : "PM"}`;
}

/** "45 min", "2 h 05 min": how long past the limit, for the delayed list. */
function shortSpan(ms: number): string {
  const minutes = Math.max(0, Math.floor(ms / 60_000));
  if (minutes < 60) return t("today.home.minutes", { count: minutes });
  return t("today.home.hoursMinutes", {
    hours: Math.floor(minutes / 60),
    minutes: String(minutes % 60).padStart(2, "0"),
  });
}
