import Link from "next/link";
import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import { Badge } from "@/core/ui";
import {
  BOARDS,
  groupsOf,
  hrefFor,
  PERIODS,
  periodName,
  stepped,
  type Asked,
  type Card,
  type Leaderboard,
  type Period,
} from "../model";
import "@/modules/campaign-reports/components/campaign-reports.css";
import "@/modules/reports/components/reports.css";
import "./scorecards.css";

export type ScorecardTab = "mine" | "team" | "leaderboard";

/** The scorecard pages side by side. A page the person may not open has no tab. */
export function ScorecardTabs({
  base,
  current,
  asked,
  team,
  leaderboard,
}: {
  base: string;
  current: ScorecardTab | null;
  asked: Asked;
  team: boolean;
  leaderboard: boolean;
}) {
  const keep: Asked = { period: asked.period, on: asked.on, page: 1 };
  const tabs: Array<[ScorecardTab, string]> = [
    ["mine", base],
    ...(team ? ([["team", `${base}/team`]] as Array<[ScorecardTab, string]>) : []),
    ...(leaderboard
      ? ([["leaderboard", `${base}/leaderboard`]] as Array<[ScorecardTab, string]>)
      : []),
  ];
  if (tabs.length < 2) return null;
  return (
    <nav className="cr-tabs" aria-label={t("scorecards.tabs.label")}>
      {tabs.map(([key, path]) => (
        <Link
          key={key}
          className="cr-tabs__item"
          href={hrefFor(path, keep)}
          aria-current={key === current ? "page" : undefined}
        >
          {t(`scorecards.tabs.${key}`)}
        </Link>
      ))}
    </nav>
  );
}

/** Day, week or month, and the way back and forward. Never past today. */
export function PeriodBar({
  path,
  asked,
  period,
  formats,
}: {
  path: string;
  asked: Asked;
  period: Period;
  formats: Formats;
}) {
  const before = stepped(period, -1)!;
  const after = stepped(period, 1);
  const kind = period.period;
  const at = (over: Partial<Asked>) => hrefFor(path, { ...asked, page: 1, ...over });
  // Another length of time around the same days: the day the person is looking at, or today.
  const around = period.to < period.today ? period.to : period.today;
  return (
    <div className="sc-period">
      <nav className="sc-period__kinds" aria-label={t("scorecards.period.label")}>
        {PERIODS.map((p) => (
          <Link
            key={p}
            className="sc-period__kind"
            href={at({ period: p, on: around === period.today ? undefined : around })}
            aria-current={p === kind ? "true" : undefined}
            scroll={false}
          >
            {t(`scorecards.period.${p}`)}
          </Link>
        ))}
      </nav>
      <div className="sc-period__steps">
        <Link className="hd-btn hd-btn--secondary" href={at({ on: before })} scroll={false}>
          {t(`scorecards.period.before.${kind}`)}
        </Link>
        <strong className="sc-period__name" role="status">
          {periodName(period, formats)}
        </strong>
        {after ? (
          <Link className="hd-btn hd-btn--secondary" href={at({ on: after })} scroll={false}>
            {t(`scorecards.period.after.${kind}`)}
          </Link>
        ) : null}
      </div>
    </div>
  );
}

/** One person at one location: the numbers, how each is made, and the way to the orders behind it. */
export function CardView({
  base,
  asked,
  card,
  weight,
  since,
  formats,
}: {
  base: string;
  asked: Asked;
  card: Card;
  weight: number;
  since: string | null;
  formats: Formats;
}) {
  return (
    <section className="sc-card" aria-label={card.branch_name}>
      <h2 className="sc-card__place">{card.branch_name}</h2>
      {groupsOf(card, formats, { weight, since }).map((g) => (
        <div key={g.key} className="sc-group">
          <h3 className="sc-group__title">{t(`scorecards.groups.${g.key}`)}</h3>
          <dl className="sc-numbers">
            {g.numbers.map((n) => (
              <div key={n.key} className="sc-number" data-number={n.key}>
                <dt>{n.label}</dt>
                <dd>
                  <span className={n.missing ? "sc-number__missing" : "sc-number__value"}>
                    {n.value}
                  </span>
                  {n.note ? <span className="sc-number__note">{n.note}</span> : null}
                  {n.place ? <Badge tone="brand">{n.place}</Badge> : null}
                  <span className="sc-number__how">{n.how}</span>
                  {n.what ? (
                    <Link
                      className="cr-link sc-number__see"
                      href={hrefFor(`${base}/orders`, {
                        ...asked,
                        loc: card.branch_id,
                        what: n.what,
                        page: 1,
                      })}
                      aria-label={t("scorecards.seeFor", { number: n.label })}
                    >
                      {t("scorecards.see")}
                    </Link>
                  ) : null}
                </dd>
              </div>
            ))}
          </dl>
        </div>
      ))}
    </section>
  );
}

/** The first names of each board. A board without a name in it is left out. */
export function Boards({ board, formats }: { board: Leaderboard; formats: Formats }) {
  const shown = BOARDS.filter((b) => board.boards[b]?.length);
  if (!shown.length) return <p className="cr-empty">{t("scorecards.leaderboard.empty")}</p>;
  return (
    <div className="sc-boards">
      {shown.map((b) => (
        <section key={b} className="sc-card" aria-labelledby={`sc-board-${b}`}>
          <h2 id={`sc-board-${b}`} className="sc-card__place">
            {t(`scorecards.leaderboard.boards.${b}`)}
          </h2>
          <ol className="sc-board">
            {board.boards[b]!.map((r, i) => (
              <li key={i} className="sc-board__row" data-me={r.is_me ? "true" : undefined}>
                <span className="sc-board__place">{r.place}</span>
                <span className="sc-board__name">
                  {r.name}
                  {r.is_me ? <Badge tone="brand">{t("scorecards.leaderboard.you")}</Badge> : null}
                </span>
                <span className="sc-board__value">{formats.count(r.value)}</span>
              </li>
            ))}
          </ol>
        </section>
      ))}
    </div>
  );
}
