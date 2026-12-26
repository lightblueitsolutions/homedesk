"use client";

import { useEffect, useState } from "react";
import { CheckCircle2 } from "lucide-react";
import { t } from "@/core/i18n";
import { coordsFromMapLink } from "@/modules/customers/lib/mapLink";
import { addressPoint, coordsText, type NewLink, type Point } from "../model";
import { postLocate } from "./client";
import { LinkSender } from "./LinkSender";
import { PointMap } from "./PointMap";
import "./locate.css";

const POLL_MS = 4_000;
/** Stops watching after 30 minutes, like the job sheet (DL-1213). */
const WATCH_MS = 30 * 60_000;

/**
 * The location part of a first entry (DL-1202): with "Send location link" chosen, staff send the
 * customer HomeDesk's own link to the number just typed (or another number, or by email); the point
 * appears here the moment the customer allows it. The map previews whatever is known so far: the
 * customer's point, else a pasted Google Maps link's point, else the saved address's point.
 * `onRequest` gives the form the link to tie to the orders once the entry is saved.
 */
export function EntryLocation({
  branchId,
  mobile,
  countryCode,
  showSender,
  typedLink,
  saved,
  onRequest,
}: {
  branchId: string;
  mobile: string | null;
  countryCode: string;
  showSender: boolean;
  typedLink: string | null;
  saved: { latitude: unknown; longitude: unknown; source?: string | null } | null;
  onRequest: (requestId: string | null) => void;
}) {
  const [link, setLink] = useState<NewLink | null>(null);
  const [captured, setCaptured] = useState<Point | null>(null);
  const [ended, setEnded] = useState(false);

  // Watch the link until the customer answers or it ends (the maker alone may read it).
  useEffect(() => {
    if (!link || captured) return;
    let stop = false;
    const started = Date.now();
    const id = window.setInterval(async () => {
      if (Date.now() - started > WATCH_MS) {
        window.clearInterval(id);
        return;
      }
      // Nothing is asked while the tab is hidden (standard 6.1 §13.3 A21, DL-3623).
      if (document.visibilityState !== "visible") return;
      const r = await postLocate<{ point: Point | null; ended: boolean }>("status", {
        requestId: link.requestId,
      });
      if (stop || !r.ok) return;
      if (r.data.point) setCaptured(r.data.point);
      else if (r.data.ended) setEnded(true);
    }, POLL_MS);
    return () => {
      stop = true;
      window.clearInterval(id);
    };
  }, [link, captured]);

  const fromLink = typedLink ? coordsFromMapLink(typedLink) : null;
  const fromSaved = saved ? addressPoint(saved.latitude, saved.longitude) : null;
  const point = captured ?? fromLink ?? fromSaved;
  const which = captured
    ? "locate.entry.fromCustomer"
    : fromLink
      ? "locate.entry.fromLink"
      : fromSaved
        ? saved?.source === "pincode_centre"
          ? "locate.entry.fromPinCode"
          : "locate.entry.fromSaved"
        : null;

  return (
    <div className="locate-entry">
      {showSender ? (
        <>
          <LinkSender
            target={{ branchId }}
            mobile={mobile}
            countryCode={countryCode}
            onLink={(l) => {
              setLink(l);
              setCaptured(null);
              setEnded(false);
              onRequest(l.requestId);
            }}
          />
          {link && !captured && !ended ? (
            <p className="locate-waiting" role="status">
              {t("locate.entry.waiting")}
            </p>
          ) : null}
          {link && ended && !captured ? (
            <p className="locate-error" role="status">
              {t("locate.entry.ended")}
            </p>
          ) : null}
          {captured ? (
            <p className="locate-got" role="status">
              <CheckCircle2 size={18} aria-hidden="true" /> {t("locate.entry.received")}
            </p>
          ) : null}
        </>
      ) : null}
      {point ? (
        <>
          <PointMap point={point} label={t("locate.map.label")} />
          <p className="locate-muted">
            {which ? t(which) : null} · <span className="locate-coords">{coordsText(point)}</span>
          </p>
        </>
      ) : (
        <p className="locate-muted">{t("locate.entry.noPoint")}</p>
      )}
    </div>
  );
}
