"use client";

import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import { ActionButton } from "@/core/ui";
import { t } from "@/core/i18n";
import { displayPhone } from "@/core/phone";
import { useFormats } from "@/core/regional/RegionalProvider";
import { useListPlace, type ListPlaceValue } from "@/modules/recurring/ui/list-place";
import type { DeclinedList } from "../model";
import "@/modules/complaints/ui/complaints.css";

/**
 * Under the recurring orders that customers refused: the customers who said no when a next step
 * suggested one, newest first, while they still have none.
 */
export function DeclinedWhenAsked({
  initial,
  refresh,
}: {
  /** Left out when the page was opened on another part: it is read when this part opens. */
  initial?: DeclinedList | null;
  refresh: (place: ListPlaceValue, page: number) => Promise<DeclinedList | null>;
}) {
  const formats = useFormats();
  const place = useListPlace();
  const [list, setList] = useState(initial ?? null);
  const [failed, setFailed] = useState(false);
  const asked = useRef(0);
  const read = useCallback(
    async (at: ListPlaceValue, page: number) => {
      const mine = ++asked.current;
      const next = await refresh(at, page).catch(() => null);
      // A late answer never replaces a newer one.
      if (mine !== asked.current) return;
      setFailed(next === null);
      if (next) setList(next);
    },
    [refresh],
  );
  // What the list on the screen was read for; the page opens with its own filters.
  const shown = useRef(initial ? place : null);
  useEffect(() => {
    if (!place || shown.current === place) return;
    const first = shown.current === null;
    const id = setTimeout(
      () => {
        shown.current = place;
        void read(place, 1);
      },
      first ? 0 : 250,
    );
    return () => clearTimeout(id);
  }, [place, read]);
  if (!place || (!list?.total && !failed)) return null;
  if (failed || !list)
    return (
      <section className="cmp" aria-label={t("nextSteps.declined.title")}>
        <h2 className="cmp-h2">{t("nextSteps.declined.title")}</h2>
        <p className="cmp-error" role="alert">
          {t("nextSteps.declined.failed")}
        </p>
        <div className="cmp-actions cmp-actions--start">
          <ActionButton
            variant="secondary"
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            onAction={() => read(place, 1)}
          >
            {t("nextSteps.declined.again")}
          </ActionButton>
        </div>
      </section>
    );
  const pages = Math.max(1, Math.ceil(list.total / list.page_size));
  const turn = (to: number) => read(place, to);
  return (
    <section className="cmp" aria-label={t("nextSteps.declined.title")}>
      <h2 className="cmp-h2">{t("nextSteps.declined.title")}</h2>
      <p className="cmp-muted">{t("nextSteps.declined.hint")}</p>
      <ul className="cmp-cards">
        {list.rows.map((r) => (
          <li key={r.id} className="cmp-card">
            <div className="cmp-card__top">
              <Link className="cmp-link cmp-card__number" href={`/customers/${r.customer_id}`}>
                {r.customer_name ?? t("nextSteps.declined.noName")}
              </Link>
            </div>
            {r.reason_text ? <p className="cmp-text">{r.reason_text}</p> : null}
            <div className="cmp-card__meta">
              <span>{t(`recurring.declinedReason.${r.declined_reason}`)}</span>
              <span>{t("nextSteps.declined.saidNoOn", { date: formats.date(r.at) })}</span>
              {r.call_back_on ? (
                <span>
                  {t("nextSteps.declined.callBack", { date: formats.date(r.call_back_on) })}
                </span>
              ) : null}
              {r.mobile ? <span>{displayPhone(r.mobile)}</span> : null}
              {r.workspace_name ? <span>{r.workspace_name}</span> : null}
              {r.branch_name ? <span>{r.branch_name}</span> : null}
              {r.by ? <span>{t("nextSteps.declined.by", { name: r.by })}</span> : null}
            </div>
          </li>
        ))}
      </ul>
      {pages > 1 ? (
        <nav className="cmp-actions" aria-label={t("nextSteps.declined.title")}>
          <ActionButton
            variant="secondary"
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            disabled={list.page <= 1}
            onAction={() => turn(list.page - 1)}
          >
            {t("nextSteps.declined.previous")}
          </ActionButton>
          <span>{t("nextSteps.declined.page", { page: list.page, pages })}</span>
          <ActionButton
            variant="secondary"
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            disabled={list.page >= pages}
            onAction={() => turn(list.page + 1)}
          >
            {t("nextSteps.declined.next")}
          </ActionButton>
        </nav>
      ) : null}
    </section>
  );
}
