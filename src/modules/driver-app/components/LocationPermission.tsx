"use client";

import Link from "next/link";
import { useCallback, useEffect, useState, useSyncExternalStore } from "react";
import { t } from "@/core/i18n";
import { permissionStep } from "../model";
import {
  isDriverApp,
  openSettings,
  requestBackground,
  requestLocation,
  requestNotifications,
  trackerPermission,
  type TrackerPermission,
} from "../native";

const noSubscribe = () => () => {};

/**
 * The location permission screen of the Android driver app (Ibrahim's item 6). It explains what is
 * recorded, when, why "Allow all the time" is needed and who sees it, BEFORE Android's own prompt,
 * as Google Play asks. One main action per step, big buttons at the bottom (Playbook 12.4).
 */
export function LocationPermission() {
  // Null while the page is drawn on the server, then whether this is the Android app.
  const inApp = useSyncExternalStore(noSubscribe, isDriverApp, () => null);
  const [perm, setPerm] = useState<TrackerPermission | null>(null);
  const [busy, setBusy] = useState(false);

  const refresh = useCallback(() => {
    void trackerPermission().then(setPerm);
  }, []);

  useEffect(() => {
    refresh();
    const onVisible = () => {
      if (document.visibilityState === "visible") refresh();
    };
    document.addEventListener("visibilitychange", onVisible);
    return () => document.removeEventListener("visibilitychange", onVisible);
  }, [refresh]);

  const act = async (fn: () => Promise<unknown>) => {
    setBusy(true);
    try {
      await fn();
    } catch {
      /* the person closed Android's prompt */
    }
    refresh();
    setBusy(false);
  };

  const step = perm ? permissionStep(perm.location) : "explain";
  const needsNotifications = perm?.notifications !== "granted";

  return (
    <div className="field-job driver-permission">
      <Link href="/field" className="field-back">
        {t("driverApp.permission.back")}
      </Link>
      <h1 className="field-title">{t("driverApp.permission.title")}</h1>
      {/* Google Play's "prominent disclosure": shown before Android's own prompt. */}
      <p className="field-note field-note--warn">
        <strong>{t("driverApp.permission.disclosure")}</strong>
      </p>
      <p className="field-text">{t("driverApp.permission.lead")}</p>

      {(["when", "why", "who", "noSignal"] as const).map((k) => (
        <section key={k} className="field-section">
          <h2 className="field-section__title">{t(`driverApp.permission.${k}Title`)}</h2>
          <p className="field-text">{t(`driverApp.permission.${k}`)}</p>
        </section>
      ))}
      <p className="field-hint">
        <Link href="/privacy">{t("driverApp.permission.privacy")}</Link>
      </p>

      {inApp === false ? (
        <p className="field-note">{t("driverApp.permission.notApp")}</p>
      ) : inApp ? (
        <div className="field-actionbar driver-permission__actions">
          {step === "explain" ? (
            <>
              <p className="field-hint">
                <strong>{t("driverApp.permission.stepLocation")}</strong>
                <br />
                {t("driverApp.permission.stepLocationHint")}
              </p>
              <button
                type="button"
                className="field-main"
                disabled={busy}
                onClick={() => act(requestLocation)}
              >
                {t("driverApp.permission.allowLocation")}
              </button>
            </>
          ) : step === "background" ? (
            <>
              <p className="field-hint">
                <strong>{t("driverApp.permission.stepBackground")}</strong>
                <br />
                {t("driverApp.permission.stepBackgroundHint")}
              </p>
              <button
                type="button"
                className="field-main"
                disabled={busy}
                onClick={() => act(requestBackground)}
              >
                {t("driverApp.permission.allowBackground")}
              </button>
            </>
          ) : step === "settings" ? (
            <>
              <p className="field-note field-note--warn">{t("driverApp.permission.denied")}</p>
              <button
                type="button"
                className="field-main"
                disabled={busy}
                onClick={() => act(openSettings)}
              >
                {t("driverApp.permission.openSettings")}
              </button>
            </>
          ) : needsNotifications ? (
            <>
              <p className="field-hint">
                <strong>{t("driverApp.permission.stepNotifications")}</strong>
                <br />
                {t("driverApp.permission.stepNotificationsHint")}
              </p>
              <button
                type="button"
                className="field-main"
                disabled={busy}
                onClick={() => act(requestNotifications)}
              >
                {t("driverApp.permission.allowNotifications")}
              </button>
            </>
          ) : (
            <>
              <p className="field-note field-note--ok">{t("driverApp.permission.done")}</p>
              <Link href="/field" className="field-main">
                {t("driverApp.permission.back")}
              </Link>
            </>
          )}
        </div>
      ) : null}
    </div>
  );
}
