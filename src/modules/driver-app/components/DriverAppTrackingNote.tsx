"use client";

import Link from "next/link";
import { t } from "@/core/i18n";
import type { AppTracking } from "./useDriverAppTracking";

/** What the job page says about tracking inside the Android driver app. */
export function DriverAppTrackingNote({ state, queued }: { state: AppTracking; queued: number }) {
  return (
    <>
      <p className="field-text">
        {state === "on"
          ? t("driverApp.tracking.on")
          : state === "starting"
            ? t("driverApp.tracking.starting")
            : state === "permission"
              ? t("driverApp.tracking.needsPermission")
              : state === "failed"
                ? t("driverApp.tracking.failed")
                : t("field.job.trackingOff")}
      </p>
      {state === "permission" ? (
        <Link href="/field/location-permission" className="field-button">
          {t("driverApp.tracking.fixPermission")}
        </Link>
      ) : null}
      {queued > 0 ? (
        <p className="field-hint">{t("driverApp.tracking.queued", { count: queued })}</p>
      ) : null}
    </>
  );
}
