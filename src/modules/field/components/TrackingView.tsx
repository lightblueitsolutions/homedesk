"use client";

import Image from "next/image";
import { useEffect, useState } from "react";
import { t } from "@/core/i18n";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import { isTimeFormat } from "@/core/regional/formats";
import type { TrackingData } from "../model";
import { LiveMap } from "./LiveMap";
import { TechnicianCard } from "@/modules/field-extras/ui/TechnicianCard";
import "./field.css";

const REFRESH_MS = 20_000;

/**
 * The customer's tracking page (Phase 1 section 8.3). Shows the branch trade name as plain text
 * and HomeDesk (no white-labelling), the delivery address, the live map with the driver's latest
 * point, driver details when the company shares them, and the order's status. Refreshes itself
 * every 20 seconds until the order is complete or cancelled.
 */
export function TrackingView({ code, initial }: { code: string; initial: TrackingData }) {
  const [data, setData] = useState<TrackingData>(initial);
  const live = data.state === "live" || data.state === "waiting";

  useEffect(() => {
    if (!live) return;
    const id = window.setInterval(async () => {
      try {
        const res = await fetch(`/api/track/${code}`, { cache: "no-store" });
        if (res.ok) setData((await res.json()) as TrackingData);
      } catch {
        /* keep showing the last update */
      }
    }, REFRESH_MS);
    return () => window.clearInterval(id);
  }, [code, live]);

  const stale = data.point?.is_stale === true;
  // The branch's clock, not the phone's: a customer abroad reads the same time as the desk (DL-5415).
  const formats = bindFormats({
    ...FALLBACK_REGIONAL,
    ...(data.time_zone ? { timeZone: data.time_zone } : {}),
    ...(isTimeFormat(data.time_format) ? { timeFormat: data.time_format } : {}),
  });
  const updated = data.point?.recorded_at ? formats.time(data.point.recorded_at) : null;

  return (
    <div className="track">
      <header className="track-head">
        {data.branch ? (
          <p className="track-branch">
            <span className="field-hint">{t("field.tracking.from")}</span> {data.branch}
          </p>
        ) : null}
        {data.job_number ? (
          <p className="field-hint">{t("field.tracking.order", { number: data.job_number })}</p>
        ) : null}
      </header>

      <main className="track-main" id="main">
        {data.state === "not_found" ? (
          <h1 className="field-title">{t("field.tracking.notFound")}</h1>
        ) : null}
        {data.state === "completed" ? (
          <h1 className="field-title">{t("field.tracking.completed")}</h1>
        ) : null}
        {data.state === "cancelled" ? (
          <h1 className="field-title">{t("field.tracking.cancelled")}</h1>
        ) : null}
        {data.state === "unavailable" ? (
          <h1 className="field-title">{t("field.tracking.unavailable")}</h1>
        ) : null}

        {data.state === "waiting" ? (
          <>
            <h1 className="field-title">{t("field.tracking.waitingTitle")}</h1>
            <p className="field-text">
              {(data.others ?? 0) === 0
                ? t("field.tracking.waitingNone")
                : data.others === 1
                  ? t("field.tracking.waitingOne")
                  : t("field.tracking.waitingOthers", { count: data.others ?? 0 })}
            </p>
          </>
        ) : null}

        {data.state === "live" ? (
          <>
            <h1 className="field-title">{t("field.tracking.liveTitle")}</h1>
            <LiveMap
              driver={stale ? null : (data.point ?? null)}
              destination={data.destination ?? null}
              label={t(
                data.destination?.is_area
                  ? "field.tracking.mapLabelArea"
                  : "field.tracking.mapLabel",
              )}
            />
            {data.destination?.is_area ? (
              <p className="field-hint">{t("field.tracking.areaHint")}</p>
            ) : null}
            <p className="field-hint" aria-live="polite">
              {updated && stale
                ? t("field.tracking.lastSeen", { time: updated })
                : updated
                  ? t("field.tracking.updated", { time: updated })
                  : t("field.tracking.waitingPoint")}
            </p>
          </>
        ) : null}

        {live && data.address ? (
          <section className="field-section">
            <h2 className="field-section__title">{t("field.tracking.address")}</h2>
            <p className="field-text">{data.address}</p>
          </section>
        ) : null}

        {live && data.driver ? (
          <section className="field-section">
            <h2 className="field-section__title">{t("field.tracking.driver")}</h2>
            <TechnicianCard
              code={code}
              name={data.driver.name}
              role={data.driver.role}
              vehicleNumber={data.driver.vehicle_number}
              hasPhoto={data.driver.has_photo}
            />
            {data.driver.phone ? (
              <div className="field-buttons">
                <a className="field-button" href={`tel:${data.driver.phone}`}>
                  {t("field.tracking.callDriver")}
                </a>
              </div>
            ) : null}
          </section>
        ) : null}
      </main>

      <footer className="track-foot">
        <Image src="/brand/homedesk-mark.svg" alt="" width={20} height={20} />
        <span>{t("field.tracking.poweredBy")}</span>
      </footer>
    </div>
  );
}
