"use client";

import Link from "next/link";
import { Card, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import type { PointsEndingList } from "../model";
import { RemindLink, type Remind } from "./RemindLink";
import "./loyalty.css";

/**
 * Everybody who loses points in the next 7 days, the first to lose them first, each with one tap to
 * remind them on WhatsApp (Phase 3 section 4.2, DL-6418). Nothing is sent by itself.
 */
export function PointsEnding({ data, remind }: { data: PointsEndingList | null; remind: Remind }) {
  const formats = useFormats();
  const people = data?.customers ?? [];
  return (
    <div className="app-stack">
      <PageHeader title={t("loyalty.ending.title")} />
      <p className="pts-muted">{t("loyalty.ending.intro")}</p>
      <Card>
        {people.length === 0 ? (
          <p className="pts-muted">{t(data ? "loyalty.ending.none" : "loyalty.ending.notYours")}</p>
        ) : (
          <ul className="pts-list">
            {people.map((p) => (
              <li key={p.id} className="pts-row">
                <span>
                  <Link className="hd-focusable" href={`/customers/${p.id}`}>
                    {p.name}
                  </Link>
                  <span className="pts-muted pts-block">
                    {t("loyalty.card.expiring", {
                      points: formats.points(p.points),
                      date: formats.day(p.on),
                    })}
                  </span>
                </span>
                <span className="pts-actions">
                  <RemindLink
                    customerId={p.id}
                    name={p.name}
                    expiring={p}
                    whatsApp={p.number}
                    remind={remind}
                  />
                  {p.number ? null : (
                    <span className="pts-muted">{t("loyalty.ending.noMobile")}</span>
                  )}
                </span>
              </li>
            ))}
          </ul>
        )}
        {data && data.total > people.length ? (
          <p className="pts-muted">
            {t("loyalty.ending.more", {
              shown: formats.count(people.length),
              total: formats.count(data.total),
            })}
          </p>
        ) : null}
      </Card>
    </div>
  );
}
