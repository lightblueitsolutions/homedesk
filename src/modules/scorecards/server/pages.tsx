import "server-only";
import Link from "next/link";
import { notFound } from "next/navigation";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { t } from "@/core/i18n";
import { getFormats } from "@/core/regional/server";
import { PageHeader } from "@/core/ui";
import { EmptyState, ReportTable } from "@/modules/campaign-reports/components/ReportParts";
import { PlaceSelect } from "../components/PlaceSelect";
import { Boards, CardView, PeriodBar, ScorecardTabs } from "../components/ScorecardParts";
import { askedFrom, groupsOf, hrefFor, ORDERS_PAGE, periodName, type Asked } from "../model";
import {
  loadLeaderboard,
  loadOrdersBehind,
  loadScorecard,
  loadScorecardSettings,
  loadTeam,
} from "./data";

// The scorecard pages, once for the office and once for the field phone. `base` is where they live.
type Query = Promise<Record<string, string | string[] | undefined>>;
const OFFICE = "/scorecards";

/** The read went wrong: said in words, because "no such page" would be untrue. */
function Failed() {
  return (
    <div className="app-stack sc">
      <PageHeader title={t("scorecards.title")} />
      <p className="sc-failed" role="alert">
        {t("scorecards.failed")}
      </p>
    </div>
  );
}

async function start(query: Query) {
  const [me, q] = await Promise.all([requireStaff(), query]);
  const [db, formats] = await Promise.all([userClient(), getFormats(me.tenantId)]);
  const settings = await loadScorecardSettings(db, me.tenantId);
  return {
    me,
    db,
    formats,
    asked: askedFrom(q),
    leaderboard: Boolean(settings?.leaderboard),
    managesTeam: me.isOwner || "insights.view_reports" in me.permissions,
  };
}

/** One's own card, or the card of somebody else for people who may see it. */
export async function ScorecardPage({ base, query }: { base: string; query: Query }) {
  const { db, formats, asked, leaderboard, managesTeam } = await start(query);
  const card = await loadScorecard(db, asked);
  if (card === "failed") return <Failed />;
  // A person who is not there and one the reader may not see look the same.
  if (!card) notFound();
  const mine: Asked = card.is_me ? { ...asked, who: undefined } : asked;
  return (
    <div className="app-stack sc">
      <PageHeader
        title={
          card.is_me
            ? t("scorecards.mine.title")
            : t("scorecards.person.title", { name: card.name })
        }
      />
      <ScorecardTabs
        base={base}
        current={card.is_me ? "mine" : "team"}
        asked={asked}
        team={managesTeam && base === OFFICE}
        leaderboard={leaderboard}
      />
      {card.is_me ? (
        <p className="cr-muted">{t("scorecards.mine.intro")}</p>
      ) : (
        <p className="cr-muted">
          <Link
            className="cr-link"
            href={hrefFor(`${base}/team`, { ...asked, who: undefined, what: undefined, page: 1 })}
          >
            {t("scorecards.person.back")}
          </Link>
        </p>
      )}
      <PeriodBar path={base} asked={mine} period={card} formats={formats} />
      {card.cards.length === 0 ? (
        <EmptyState>
          {card.is_me
            ? t("scorecards.mine.empty")
            : t("scorecards.person.empty", { name: card.name })}
        </EmptyState>
      ) : (
        card.cards.map((c) => (
          <div key={c.branch_id} className="sc">
            <CardView
              base={base}
              asked={{ ...mine, on: asked.on }}
              card={c}
              weight={card.delivery_weight}
              since={card.overdue_since}
              formats={formats}
            />
            {!card.is_me && c.ratings === undefined ? (
              <p className="cr-muted">
                {t("scorecards.person.noRatings", { place: c.branch_name })}
              </p>
            ) : null}
          </div>
        ))
      )}
    </div>
  );
}

/** Everybody at one location, for people with "View reports" there. */
export async function TeamPage({ base, query }: { base: string; query: Query }) {
  const { db, formats, asked, leaderboard } = await start(query);
  const team = await loadTeam(db, asked);
  if (team === "failed") return <Failed />;
  if (!team) notFound();
  const path = `${base}/team`;
  const facts = { weight: 50, since: null };
  const seen = [
    "deliveries",
    ...(team.sees_ratings ? ["driver_average", "score"] : []),
    "finished",
    ...(team.sees_ratings ? ["average"] : []),
    ...(team.sees_money ? ["overdue_days"] : []),
    "taken",
    "sent_on_time",
    "leads",
    ...(team.sees_money ? ["sales"] : []),
  ];
  // The values are the card's own words, so the list and the card never say two things.
  const numbersOf = (row: (typeof team.rows)[number]) => {
    const all = groupsOf(row, formats, facts).flatMap((g) => g.numbers);
    return seen.flatMap((key) => all.filter((n) => n.key === key));
  };
  return (
    <div className="app-stack sc">
      <PageHeader title={t("scorecards.team.title")} />
      <ScorecardTabs base={base} current="team" asked={asked} team leaderboard={leaderboard} />
      <p className="cr-muted">{t("scorecards.team.intro")}</p>
      <PlaceSelect
        path={path}
        asked={asked}
        label={t("scorecards.team.place")}
        places={team.branches}
        value={team.branch_id}
      />
      <PeriodBar path={path} asked={asked} period={team} formats={formats} />
      {team.rows.length === 0 ? (
        <EmptyState>{t("scorecards.team.empty")}</EmptyState>
      ) : (
        <ul className="sc-people" aria-label={t("scorecards.team.title")}>
          {team.rows.map((r) => (
            <li key={r.staff_id} className="sc-people__row">
              <Link
                className="cr-link sc-people__name"
                href={hrefFor(base, {
                  period: asked.period,
                  on: asked.on,
                  who: r.staff_id,
                  page: 1,
                })}
              >
                {r.name}
              </Link>
              <dl className="sc-people__numbers">
                {numbersOf(r).map((n) => (
                  <div key={n.key}>
                    <dt>{t(`scorecards.numbers.${n.key}`)}</dt>
                    <dd>{n.value}</dd>
                  </div>
                ))}
              </dl>
            </li>
          ))}
        </ul>
      )}
      {team.sees_ratings ? null : <p className="cr-muted">{t("scorecards.team.noRatings")}</p>}
    </div>
  );
}

/** The orders behind one number. It holds what was counted, and shows what the reader may open. */
export async function OrdersPage({
  base,
  jobPath,
  query,
}: {
  base: string;
  jobPath: string;
  query: Query;
}) {
  const { db, formats, asked } = await start(query);
  if (!asked.what || !asked.loc) notFound();
  const [card, behind] = await Promise.all([loadScorecard(db, asked), loadOrdersBehind(db, asked)]);
  if (card === "failed" || behind === "failed") return <Failed />;
  if (!card || !behind) notFound();
  const path = `${base}/orders`;
  const last = Math.max(1, Math.ceil(behind.shown / ORDERS_PAGE));
  const step = (page: number, label: string) => (
    <Link className="hd-btn hd-btn--secondary" href={hrefFor(path, { ...asked, page })}>
      {label}
    </Link>
  );
  return (
    <div className="app-stack sc">
      <PageHeader
        title={t("scorecards.orders.title", {
          number: t(`scorecards.orders.names.${asked.what}`),
          name: card.name,
        })}
      />
      <p className="cr-muted">
        <Link
          className="cr-link"
          href={hrefFor(base, { period: asked.period, on: asked.on, who: asked.who, page: 1 })}
        >
          {t("scorecards.orders.back")}
        </Link>
      </p>
      <p>
        {periodName(card, formats)}
        {". "}
        {t("scorecards.orders.total", { n: behind.total })}
        {behind.hidden > 0 ? ` ${t("scorecards.orders.hidden", { n: behind.hidden })}` : ""}
      </p>
      <ReportTable
        title={t(`scorecards.orders.names.${asked.what}`)}
        rows={behind.rows}
        rowKey={(r) => r.id}
        empty={t("scorecards.orders.empty")}
        columns={[
          {
            key: "order",
            header: t("scorecards.orders.order"),
            whole: true,
            cell: (r) => (
              <Link className="cr-link" href={`${jobPath}/${r.id}`}>
                {r.number}
              </Link>
            ),
          },
          {
            key: "at",
            header: t("scorecards.orders.at"),
            whole: true,
            cell: (r) => formats.dateTime(r.at),
          },
          {
            key: "workspace",
            header: t("scorecards.orders.workspace"),
            cell: (r) => r.workspace ?? "",
          },
          ...(asked.what === "driver_rating" || asked.what === "rating"
            ? [
                {
                  key: "stars",
                  header: t("scorecards.orders.stars"),
                  numeric: true,
                  cell: (r: (typeof behind.rows)[number]) => formats.count(r.stars),
                },
              ]
            : []),
          ...(asked.what === "sale"
            ? [
                {
                  key: "amount",
                  header: t("scorecards.orders.amount"),
                  numeric: true,
                  cell: (r: (typeof behind.rows)[number]) => formats.money(r.amount),
                },
              ]
            : []),
          ...(asked.what === "sent"
            ? [
                {
                  key: "late",
                  header: t("scorecards.orders.onTime"),
                  cell: (r: (typeof behind.rows)[number]) =>
                    t(r.late ? "scorecards.orders.late" : "scorecards.orders.inTime"),
                },
              ]
            : []),
        ]}
      />
      {last > 1 ? (
        <div className="rp-pager">
          <p className="cr-muted" role="status">
            {t("reports.showing", {
              from: formats.count((asked.page - 1) * ORDERS_PAGE + 1),
              to: formats.count(Math.min(behind.shown, asked.page * ORDERS_PAGE)),
              count: formats.count(behind.shown),
            })}
          </p>
          <nav className="rp-pager__links" aria-label={t("reports.pages")}>
            {asked.page > 1 ? step(asked.page - 1, t("reports.previous")) : null}
            {asked.page < last ? step(asked.page + 1, t("reports.next")) : null}
          </nav>
        </div>
      ) : null}
    </div>
  );
}

/** The leaderboard, only while the Owner has it switched on: the database answers nothing else. */
export async function LeaderboardPage({ base, query }: { base: string; query: Query }) {
  const { db, formats, asked, managesTeam } = await start(query);
  const board = await loadLeaderboard(db, asked);
  if (board === "failed") return <Failed />;
  if (!board) notFound();
  const path = `${base}/leaderboard`;
  return (
    <div className="app-stack sc">
      <PageHeader title={t("scorecards.leaderboard.title")} />
      <ScorecardTabs
        base={base}
        current="leaderboard"
        asked={asked}
        team={managesTeam && base === OFFICE}
        leaderboard
      />
      <p className="cr-muted">
        {t("scorecards.leaderboard.intro", {
          place: board.branches.find((b) => b.id === board.branch_id)?.name ?? "",
        })}
      </p>
      <PlaceSelect
        path={path}
        asked={asked}
        label={t("scorecards.team.place")}
        places={board.branches}
        value={board.branch_id}
      />
      <PeriodBar path={path} asked={asked} period={board} formats={formats} />
      <Boards board={board} formats={formats} />
    </div>
  );
}
