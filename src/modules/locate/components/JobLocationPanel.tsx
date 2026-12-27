"use client";

import { useCallback, useEffect, useId, useState } from "react";
import { ExternalLink, MapPin } from "lucide-react";
import { ActionButton, Badge, Button, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import {
  coordsText,
  pointMapsUrl,
  type JobLocation,
  type LocateErrorKey,
  type Point,
} from "../model";
import { postLocate } from "./client";
import { LinkSender } from "./LinkSender";
import { PointMap } from "./PointMap";
import "./locate.css";

const REFRESH_MS = 5_000;
const REFRESH_FOR_MS = 30 * 60_000;

/**
 * An order's customer location (DL-1203, DL-1204): the point on a fairly large map with its
 * coordinates and "Open in Maps", how it came, and, for people who may change the order, three ways
 * to change it at any time: send a new location link, paste a Google Maps link, or place the pin on
 * the map. Every change is kept in the history below. While a link waits for the customer, the
 * panel checks every few seconds and shows the point as soon as it arrives.
 */
export function JobLocationPanel({
  data: initial,
  variant = "desk",
}: {
  data: JobLocation;
  variant?: "desk" | "phone";
}) {
  const linkId = useId();
  const [data, setData] = useState<JobLocation>(initial);
  const [draft, setDraft] = useState<Point | null>(null);
  const [pinning, setPinning] = useState(false);
  const [pasting, setPasting] = useState(false);
  const [link, setLink] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<LocateErrorKey | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [waitingSince, setWaitingSince] = useState<number | null>(() =>
    initial.openLink ? Date.now() : null,
  );

  const reload = useCallback(async () => {
    const r = await postLocate<{ location: JobLocation }>("job", { jobId: initial.jobId });
    if (r.ok) setData(r.data.location);
  }, [initial.jobId]);

  // While a link is open, look for the customer's answer (a small read, every few seconds).
  const open = Boolean(data.openLink);
  useEffect(() => {
    if (!open || waitingSince === null) return;
    const id = window.setInterval(() => {
      if (Date.now() - waitingSince > REFRESH_FOR_MS) window.clearInterval(id);
      // Nothing is asked while the tab is hidden (standard 6.1 §13.3 A21, DL-3623).
      else if (document.visibilityState === "visible") void reload();
    }, REFRESH_MS);
    return () => window.clearInterval(id);
  }, [open, waitingSince, reload]);

  const shown = pinning ? (draft ?? data.point) : data.point;
  const formats = useFormats();
  const time = formats.dateTime;

  const run = async (
    action: "set_point" | "revoke",
    body: Record<string, unknown>,
    done: string,
  ) => {
    setBusy(true);
    setError(null);
    setNote(null);
    const r = await postLocate(action, body);
    if (!r.ok) {
      setBusy(false);
      setError(r.error);
      return false;
    }
    // Busy until the new point shows (standard 8.1 section 25.4).
    await reload();
    setBusy(false);
    setNote(done);
    return true;
  };

  const savePin = async () => {
    if (!draft) return;
    if (
      await run(
        "set_point",
        { jobId: data.jobId, source: "pin", ...draft },
        t("locate.job.pinSaved"),
      )
    ) {
      setPinning(false);
      setDraft(null);
    }
  };
  const saveLink = async () => {
    if (
      await run(
        "set_point",
        { jobId: data.jobId, source: "map_link", link: link.trim() },
        t("locate.job.linkSaved"),
      )
    ) {
      setPasting(false);
      setLink("");
    }
  };

  return (
    <section
      className={`locate-panel locate-panel--${variant}`}
      aria-labelledby={`locate-${data.jobId}`}
    >
      <h2 id={`locate-${data.jobId}`} className="locate-panel__title">
        <MapPin size={18} aria-hidden="true" /> {t("locate.job.title")}
      </h2>

      {!data.hasAddress ? <p className="locate-muted">{t("locate.job.noAddress")}</p> : null}
      {data.hasAddress && data.linkMissing && !data.openLink && data.source !== "customer_link" ? (
        <p className="locate-error" role="status">
          {t("locate.job.linkMissing")}
        </p>
      ) : null}

      {data.hasAddress ? (
        <>
          {data.point && data.source ? (
            <p className="locate-row">
              <Badge tone={data.source === "pincode_centre" ? "neutral" : "brand"} dot={false}>
                {t(`locate.source.${data.source}`)}
              </Badge>
            </p>
          ) : (
            <p className="locate-muted">{t("locate.job.noPoint")}</p>
          )}
          <PointMap
            point={shown}
            label={t("locate.map.label")}
            onPick={pinning ? setDraft : undefined}
            size={variant === "phone" ? "small" : "large"}
          />
          {/* The middle of a pin code area is nobody's door: no numbers to pass on, no way there. */}
          {shown && (draft || data.source !== "pincode_centre") ? (
            <div className="locate-row locate-row--wrap">
              <span className="locate-coords">{coordsText(shown)}</span>
              {/* The field job screen already has its own big "Open in maps" button. */}
              {variant === "desk" ? (
                <a
                  className="hd-btn hd-btn--secondary hd-focusable locate-open"
                  href={pointMapsUrl(shown)}
                  target="_blank"
                  rel="noopener noreferrer"
                >
                  <ExternalLink size={16} aria-hidden="true" />
                  {t("locate.job.openMaps")}
                </a>
              ) : null}
            </div>
          ) : null}
          {data.source === "pincode_centre" ? (
            <p className="locate-muted">{t("locate.job.approximate")}</p>
          ) : null}
        </>
      ) : null}

      {data.canChange ? (
        <div className="locate-change">
          {data.openLink ? (
            <div className="locate-row locate-row--wrap">
              <p className="locate-waiting" role="status">
                {t("locate.job.waiting", { time: time(data.openLink.expiresAt) })}
              </p>
              <ActionButton
                actsAtOnce
                busyLabel={t("core.feel.working")}
                doneLabel={false}
                type="button"
                variant="ghost"
                disabled={busy}
                onAction={() =>
                  run("revoke", { requestId: data.openLink!.requestId }, t("locate.job.stopped"))
                }
              >
                {t("locate.job.stop")}
              </ActionButton>
            </div>
          ) : null}

          {data.isFeatureOn && variant === "desk" ? (
            <>
              <h3 className="locate-panel__sub">{t("locate.job.askCustomer")}</h3>
              <LinkSender
                target={{ jobId: data.jobId }}
                mobile={data.mobile}
                countryCode={data.countryCode}
                onLink={() => {
                  setWaitingSince(Date.now());
                  void reload();
                }}
              />
            </>
          ) : null}

          <h3 className="locate-panel__sub">{t("locate.job.changeTitle")}</h3>
          <div className="locate-row locate-row--wrap">
            <Button
              type="button"
              variant="secondary"
              disabled={busy}
              onClick={() => {
                setPinning(!pinning);
                setDraft(null);
                setPasting(false);
              }}
            >
              {pinning ? t("locate.job.cancelPin") : t("locate.job.placePin")}
            </Button>
            <Button
              type="button"
              variant="secondary"
              disabled={busy}
              onClick={() => {
                setPasting(!pasting);
                setPinning(false);
              }}
            >
              {t("locate.job.pasteLink")}
            </Button>
          </div>
          {pinning ? (
            <div className="locate-row locate-row--wrap">
              <p className="locate-muted">{t("locate.job.pinHint")}</p>
              <ActionButton
                doneLabel={false}
                type="button"
                variant="primary"
                disabled={busy || !draft}
                onAction={() => savePin()}
              >
                {t("locate.job.savePin")}
              </ActionButton>
            </div>
          ) : null}
          {pasting ? (
            <div className="locate-inline">
              <Field id={linkId} label={t("locate.job.linkLabel")} hint={t("locate.job.linkHint")}>
                <Input
                  id={linkId}
                  type="url"
                  inputMode="url"
                  autoComplete="off"
                  maxLength={2000}
                  value={link}
                  onChange={(e) => setLink(e.target.value)}
                />
              </Field>
              <ActionButton
                doneLabel={false}
                type="button"
                variant="primary"
                disabled={busy || !link.trim()}
                onAction={() => saveLink()}
              >
                {t("locate.job.saveLink")}
              </ActionButton>
            </div>
          ) : null}
          <p className="locate-status" role="status" aria-live="polite">
            {error ? <span className="locate-error">{t(`locate.errors.${error}`)}</span> : note}
          </p>
        </div>
      ) : null}

      {data.history.length ? (
        <details className="locate-history">
          <summary>{t("locate.job.history", { count: data.history.length })}</summary>
          <ol>
            {data.history.map((h) => (
              <li key={h.id}>
                <span>{time(h.at)}</span> · <span>{t(`locate.source.${h.source}`)}</span>
                {h.by ? <span> · {h.by}</span> : <span> · {t("locate.job.byCustomer")}</span>}
                {h.point ? (
                  <span className="locate-coords"> · {coordsText(h.point)}</span>
                ) : (
                  <span> · {t("locate.job.erased")}</span>
                )}
              </li>
            ))}
          </ol>
        </details>
      ) : null}
    </section>
  );
}
