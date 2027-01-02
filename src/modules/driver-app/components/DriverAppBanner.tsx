"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { t } from "@/core/i18n";
import { trackerPermission } from "../native";

/**
 * In the Android driver app only: a short note on every driver screen until location is allowed
 * all the time, with the way to the permission screen. Shows nothing in a browser.
 */
export function DriverAppBanner() {
  const [show, setShow] = useState(false);
  useEffect(() => {
    let live = true;
    const check = async () => {
      const p = await trackerPermission();
      if (live) setShow(Boolean(p && p.location !== "always"));
    };
    void check();
    const onVisible = () => {
      if (document.visibilityState === "visible") void check();
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      live = false;
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, []);
  if (!show) return null;
  return (
    <div className="field-note field-note--warn driver-app-banner" role="status">
      <span>{t("driverApp.banner.text")}</span>
      <Link href="/field/location-permission" className="field-button">
        {t("driverApp.banner.action")}
      </Link>
    </div>
  );
}
