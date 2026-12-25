"use client";

import Link from "next/link";
import { useState } from "react";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Badge, Tabs } from "@/core/ui";
import { LiveTimer, ServerClock } from "@/modules/jobs/components/LiveTimer";
import { routeUrl, type FieldHomeData } from "../model";
import "./field.css";

/**
 * Field staff home (Phase 1 section 8.1; Playbook 12.4): three tabs only. Upcoming lists the job in
 * progress first, then the rest in order, each with its two live timers (Ibrahim's requirement 4).
 * The one main action at the bottom opens the whole route in the phone's maps app.
 */
export function FieldHome({ data }: { data: FieldHomeData }) {
  const formats = useFormats();
  const [tab, setTab] = useState("upcoming");
  const route = routeUrl(data.upcoming);
  return (
    <ServerClock serverTime={data.server_time}>
      <div className="field-home">
        <h1 className="field-title">{t("field.home.title")}</h1>
        <div className="field-tabs">
          <Tabs
            items={[
              { id: "upcoming", label: t("field.home.tabs.upcoming"), count: data.upcoming.length },
              {
                id: "completed",
                label: t("field.home.tabs.completed"),
                count: data.completed_today.length,
              },
              { id: "cash", label: t("field.home.tabs.cash") },
            ]}
            value={tab}
            onChange={setTab}
          />
        </div>
        {tab === "upcoming" ? (
          data.upcoming.length === 0 ? (
            <p className="app-empty">{t("field.home.emptyUpcoming")}</p>
          ) : (
            <ol className="field-list">
              {data.upcoming.map((c, i) => (
                <li key={c.id}>
                  <Link
                    href={`/field/jobs/${c.id}`}
                    className="field-card"
                    aria-label={t("field.home.open", { number: c.job_number })}
                  >
                    <span className="field-card__top">
                      <span className="field-card__number">{c.job_number}</span>
                      {c.stage_tag === "in_progress" ? (
                        <Badge tone="brand">{t("field.home.now")}</Badge>
                      ) : i === 0 || (i === 1 && data.upcoming[0]?.stage_tag === "in_progress") ? (
                        <Badge tone="info">{t("field.home.next")}</Badge>
                      ) : null}
                      <Badge tone={c.is_dispatched ? "neutral" : "warn"}>
                        {c.is_dispatched ? c.stage_name : t("field.home.notDispatched")}
                      </Badge>
                    </span>
                    <span className="field-card__name">{c.customer_name}</span>
                    {c.address_text ? (
                      <span className="field-card__line">
                        {[c.address_text, c.landmark].filter(Boolean).join(", ")}
                      </span>
                    ) : null}
                    <span className="field-card__line field-card__muted">
                      {c.workspace} ·{" "}
                      {t("field.home.requested", { day: formats.day(c.requested_on) })}
                      {c.requested_window ? ` · ${c.requested_window}` : ""}
                    </span>
                    <span className="field-card__timers">
                      <LiveTimer since={c.entered_at} label={t("field.home.sinceEntry")} />
                      <LiveTimer since={c.stage_changed_at} label={t("field.home.sinceStage")} />
                    </span>
                  </Link>
                </li>
              ))}
            </ol>
          )
        ) : null}
        {tab === "completed" ? (
          data.completed_today.length === 0 ? (
            <p className="app-empty">{t("field.home.emptyCompleted")}</p>
          ) : (
            <ol className="field-list">
              {data.completed_today.map((c) => (
                <li key={c.id}>
                  <Link
                    href={`/field/jobs/${c.id}`}
                    className="field-card"
                    aria-label={t("field.home.open", { number: c.job_number })}
                  >
                    <span className="field-card__top">
                      <span className="field-card__number">{c.job_number}</span>
                    </span>
                    <span className="field-card__name">{c.customer_name}</span>
                    <span className="field-card__line field-card__muted">
                      {c.workspace} ·{" "}
                      {t("field.home.completedAt", { time: formats.time(c.completed_at) })}
                    </span>
                  </Link>
                </li>
              ))}
            </ol>
          )
        ) : null}
        {tab === "cash" ? (
          <>
            <p className="app-empty">{t("field.home.cashHelp")}</p>
            <p>
              <Link className="field-button" href="/field/driver-pay">
                {t("driverPay.mine.open")}
              </Link>
            </p>
            <div className="field-actionbar">
              <Link className="field-main" href="/field/cash">
                {t("field.home.cashOpen")}
              </Link>
            </div>
          </>
        ) : null}
        {tab === "upcoming" && route ? (
          <div className="field-actionbar">
            <a className="field-main" href={route} target="_blank" rel="noopener noreferrer">
              {t("field.home.route")}
            </a>
            <p className="field-hint">{t("field.home.routeHint")}</p>
          </div>
        ) : null}
      </div>
    </ServerClock>
  );
}
