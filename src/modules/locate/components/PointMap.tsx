"use client";

import { useEffect, useRef } from "react";
import type * as Leaflet from "leaflet";
import "leaflet/dist/leaflet.css";
import { t } from "@/core/i18n";
import { countMapLoad } from "@/core/maps/count-load";
import type { Point } from "../model";

// Free map tiles through an open map library (assumption 01-11): OpenStreetMap by default, no
// paid map key. The tile address can be changed in the server settings without a code change.
const TILES =
  process.env.NEXT_PUBLIC_MAP_TILE_URL || "https://tile.openstreetmap.org/{z}/{x}/{y}.png";
// No point yet: show the whole world (no country is assumed); staff zoom to the place.
const WORLD: [number, number] = [20, 0];

type State = { L: typeof Leaflet | null; map: Leaflet.Map | null; pin: Leaflet.Marker | null };

/**
 * One customer point on a map, fairly large. Loads the map library only when shown. With
 * `onPick`, staff tap the map to drop the pin or drag it; the new point is handed back (the screen
 * saves it). Without it, the map only shows the point.
 */
export function PointMap({
  point,
  onPick,
  label,
  size = "large",
}: {
  point: Point | null;
  onPick?: (p: Point) => void;
  label: string;
  size?: "large" | "small";
}) {
  const box = useRef<HTMLDivElement>(null);
  const state = useRef<State>({ L: null, map: null, pin: null });
  const latest = useRef({ point, onPick });

  useEffect(() => {
    latest.current = { point, onPick };
    const s = state.current;
    if (s.L && s.map) place(s, point, Boolean(onPick), latest);
  }, [point, onPick]);

  useEffect(() => {
    let cancelled = false;
    const s = state.current;
    void import("leaflet").then((mod) => {
      const L = ((mod as unknown as { default?: typeof Leaflet }).default ?? mod) as typeof Leaflet;
      if (cancelled || !box.current || s.map) return;
      const p = latest.current.point;
      s.L = L;
      s.map = L.map(box.current, { scrollWheelZoom: false }).setView(
        p ? [p.latitude, p.longitude] : WORLD,
        p ? 16 : 2,
      );
      L.tileLayer(TILES, {
        maxZoom: 19,
        attribution: t("locate.map.attribution"),
        referrerPolicy: "origin",
      }).addTo(s.map);
      s.map.on("click", (e: Leaflet.LeafletMouseEvent) => {
        const pick = latest.current.onPick;
        if (pick) pick(round(e.latlng.lat, e.latlng.lng));
      });
      place(s, p, Boolean(latest.current.onPick), latest);
      void countMapLoad().catch(() => undefined);
    });
    return () => {
      cancelled = true;
      s.map?.remove();
      s.map = null;
      s.pin = null;
    };
  }, []);

  return (
    <div ref={box} className={`locate-map locate-map--${size}`} role="region" aria-label={label} />
  );
}

function round(lat: number, lng: number): Point {
  return { latitude: Math.round(lat * 1e6) / 1e6, longitude: Math.round(lng * 1e6) / 1e6 };
}

/** Puts (or moves) the pin and keeps it in view. */
function place(
  s: State,
  p: Point | null,
  draggable: boolean,
  pickRef: { current: { onPick?: (p: Point) => void } },
) {
  const { L, map } = s;
  if (!L || !map) return;
  if (!p) {
    s.pin?.remove();
    s.pin = null;
    return;
  }
  const icon = L.divIcon({
    className: "",
    html: `<span class="locate-pin" title="${t("locate.map.pin")}"></span>`,
    iconSize: [26, 26],
    iconAnchor: [13, 13],
  });
  if (s.pin) s.pin.setLatLng([p.latitude, p.longitude]);
  else {
    s.pin = L.marker([p.latitude, p.longitude], { icon, keyboard: false, draggable }).addTo(map);
    s.pin.on("dragend", () => {
      const pick = pickRef.current.onPick;
      const ll = s.pin?.getLatLng();
      if (pick && ll) pick(round(ll.lat, ll.lng));
    });
  }
  if (draggable) s.pin.dragging?.enable();
  else s.pin.dragging?.disable();
  map.setView([p.latitude, p.longitude], Math.max(map.getZoom(), 15));
}
