"use client";

import { useEffect, useRef } from "react";
import type * as Leaflet from "leaflet";
import "leaflet/dist/leaflet.css";
import { t } from "@/core/i18n";
import type { Destination } from "../model";

type Point = { latitude: number; longitude: number };
type Markers = {
  driver: Leaflet.Marker | null;
  dest: Leaflet.Marker | null;
  area: Leaflet.Circle | null;
};
// A pin code covers a town quarter or several villages. The circle says "around here", no more.
const AREA_METRES = 2500;

// Free-tier map tiles through an open map library (assumption 01-11). The tile address can be
// changed in the server settings without a code change; OpenStreetMap is the default.
const TILES =
  process.env.NEXT_PUBLIC_MAP_TILE_URL || "https://tile.openstreetmap.org/{z}/{x}/{y}.png";

/** Puts (or moves) the two markers, or the circle of an area, and keeps both in view. */
function placeMarkers(
  L: typeof Leaflet,
  map: Leaflet.Map,
  markers: Markers,
  driver: Point | null,
  destination: Destination | null,
) {
  const exact = destination?.is_area ? null : destination;
  const area = destination?.is_area ? destination : null;
  const icon = (cls: string, title: string) =>
    L.divIcon({
      className: "",
      html: `<span class="field-pin ${cls}" title="${title}"></span>`,
      iconSize: [22, 22],
      iconAnchor: [11, 11],
    });
  const put = (key: "driver" | "dest", p: Point | null, cls: string, title: string) => {
    const cur = markers[key];
    if (!p) {
      cur?.remove();
      markers[key] = null;
      return;
    }
    if (cur) cur.setLatLng([p.latitude, p.longitude]);
    else
      markers[key] = L.marker([p.latitude, p.longitude], {
        icon: icon(cls, title),
        keyboard: false,
      }).addTo(map);
  };
  put("dest", exact, "field-pin--dest", t("field.tracking.you"));
  markers.area?.remove();
  markers.area = area
    ? L.circle([area.latitude, area.longitude], {
        radius: AREA_METRES,
        className: "field-area",
        interactive: false,
      }).addTo(map)
    : null;
  put("driver", driver, "field-pin--driver", t("field.tracking.driverPin"));
  if (markers.area) {
    // The whole area in view, and the driver with it: never close up on its middle.
    const all = markers.area.getBounds();
    if (driver) all.extend([driver.latitude, driver.longitude]);
    map.fitBounds(all, { padding: [16, 16] });
    return;
  }
  const pts = [driver, exact].filter((p): p is Point => Boolean(p));
  if (pts.length === 2)
    map.fitBounds(L.latLngBounds(pts.map((p) => [p.latitude, p.longitude])), {
      padding: [32, 32],
      maxZoom: 16,
    });
  else if (pts.length === 1)
    map.setView([pts[0]!.latitude, pts[0]!.longitude], Math.max(map.getZoom(), 14));
}

/**
 * A small live map: the driver's latest point and the destination, kept in view. Loads the map
 * library only when shown. Markers are drawn with CSS (no image files).
 */
export function LiveMap({
  driver,
  destination,
  label,
}: {
  driver: Point | null;
  destination: Destination | null;
  label: string;
}) {
  const box = useRef<HTMLDivElement>(null);
  const state = useRef<{ L: typeof Leaflet | null; map: Leaflet.Map | null; markers: Markers }>({
    L: null,
    map: null,
    markers: { driver: null, dest: null, area: null },
  });
  const latest = useRef({ driver, destination });

  useEffect(() => {
    latest.current = { driver, destination };
    const s = state.current;
    if (s.L && s.map) placeMarkers(s.L, s.map, s.markers, driver, destination);
  }, [driver, destination]);

  useEffect(() => {
    let cancelled = false;
    const s = state.current;
    void import("leaflet").then((mod) => {
      const L = ((mod as unknown as { default?: typeof Leaflet }).default ?? mod) as typeof Leaflet;
      if (cancelled || !box.current || s.map) return;
      const { driver: d, destination: dest } = latest.current;
      const start = dest ?? d;
      s.L = L;
      s.map = L.map(box.current).setView(
        [start?.latitude ?? 20.59, start?.longitude ?? 78.96],
        start ? 14 : 4,
      );
      L.tileLayer(TILES, {
        maxZoom: 19,
        attribution: t("field.map.attribution"),
        referrerPolicy: "origin",
      }).addTo(s.map);
      placeMarkers(L, s.map, s.markers, d, dest);
    });
    return () => {
      cancelled = true;
      s.map?.remove();
      s.map = null;
      s.markers = { driver: null, dest: null, area: null };
    };
  }, []);

  return <div ref={box} className="field-map" role="region" aria-label={label} />;
}
