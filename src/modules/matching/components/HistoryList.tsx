import Link from "next/link";
import { Card } from "@/core/ui";
import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import { HISTORY_PAGE, openCount, type History } from "../model";
import { Pages } from "./Pages";

/** The comparisons made before, newest first. A saved result never changes. */
export function HistoryList({
  history,
  page,
  formats: f,
}: {
  history: History;
  page: number;
  formats: Formats;
}) {
  return (
    <>
      <Card title={t("matching.history.title")} flush>
        {history.items.length === 0 ? (
          <p className="match-empty">{t("matching.history.empty")}</p>
        ) : (
          <ul className="match-history">
            {history.items.map((u) => {
              const open = openCount(u);
              return (
                <li key={u.id}>
                  <Link className="match-history__row" href={`/money/matching/${u.id}`}>
                    <span className="match-history__what">
                      <span className="match-strong">
                        {t("matching.range", {
                          from: f.day(u.compared_from),
                          to: f.day(u.compared_to),
                        })}
                      </span>
                      <span className="match-muted">
                        {u.branch_name} · {u.file_name}
                      </span>
                      <span className="match-muted">
                        {t("matching.history.made", {
                          when: f.dateTime(u.created_at),
                          who: u.made_by,
                        })}
                      </span>
                    </span>
                    <span
                      className={
                        open
                          ? "match-tag match-tag--look"
                          : u.matched_count
                            ? "match-tag match-tag--good"
                            : "match-tag"
                      }
                    >
                      {open
                        ? t("matching.history.open", { count: f.count(open) })
                        : t(
                            u.matched_count
                              ? "matching.history.allMatch"
                              : "matching.history.nothing",
                          )}
                    </span>
                  </Link>
                </li>
              );
            })}
          </ul>
        )}
      </Card>
      <Pages
        page={page}
        size={HISTORY_PAGE}
        total={history.total}
        formats={f}
        href={(p) => `/money/matching?page=${p}`}
        words={{ back: t("matching.history.newer"), next: t("matching.history.older") }}
      />
    </>
  );
}
