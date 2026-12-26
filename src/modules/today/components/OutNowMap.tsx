"use client";

import { useEffect, useRef } from "react";
import type * as Leaflet from "leaflet";
import "leaflet/dist/leaflet.css";
import { t } from "@/core/i18n";
import { countMapLoad } from "@/core/maps/count-load";
import { boundsOf } from "../model";

// Same free map tiles as the field module (assumption 01-11), changeable in the server settings.
const TILES =
  process.env.NEXT_PUBLIC_MAP_TILE_URL || "https://tile.openstreetmap.org/{z}/{x}/{y}.png";

export interface MapPin {
  id: string;
  latitude: number;
  longitude: number;
  /** Shown when the pin is pointed at: the job number and who is on it. Plain text only. */
  title: string;
  isLastSeen: boolean;
}

/**
 * Every job out now on one map. Loads the map library only when shown; pins are drawn with CSS
 * (no image files) and keep every job in view. Pins only move when a refresh brings new points.
 */
export function OutNowMap({ pins }: { pins: MapPin[] }) {
  const box = useRef<HTMLDivElement>(null);
  const state = useRef<{
    L: typeof Leaflet | null;
    map: Leaflet.Map | null;
    layer: Leaflet.LayerGroup | null;
  }>({ L: null, map: null, layer: null });
  const latest = useRef(pins);

  const draw = () => {
    const { L, map, layer } = state.current;
    if (!L || !map || !layer) return;
    layer.clearLayers();
    for (const p of latest.current) {
      const pin = document.createElement("span");
      pin.className = `today-pin${p.isLastSeen ? " today-pin--stale" : ""}`;
      pin.title = p.title; // set as text, never as markup
      L.marker([p.latitude, p.longitude], {
        icon: L.divIcon({ className: "", html: pin, iconSize: [20, 20], iconAnchor: [10, 10] }),
        keyboard: false,
      }).addTo(layer);
    }
    const b = boundsOf(latest.current);
    if (b) map.fitBounds(b, { padding: [32, 32], maxZoom: 15 });
  };

  useEffect(() => {
    latest.current = pins;
    draw();
  });

  useEffect(() => {
    let cancelled = false;
    const s = state.current;
    void import("leaflet").then((mod) => {
      const L = ((mod as unknown as { default?: typeof Leaflet }).default ?? mod) as typeof Leaflet;
      if (cancelled || !box.current || s.map) return;
      s.L = L;
      s.map = L.map(box.current).setView([20.59, 78.96], 4);
      L.tileLayer(TILES, {
        maxZoom: 19,
        attribution: t("field.map.attribution"),
        referrerPolicy: "origin",
      }).addTo(s.map);
      s.layer = L.layerGroup().addTo(s.map);
      draw();
      void countMapLoad().catch(() => undefined);
    });
    return () => {
      cancelled = true;
      s.map?.remove();
      s.map = null;
      s.layer = null;
    };
    // The map is made once; later pin changes go through draw() above.
  }, []);

  return <div ref={box} className="today-map" role="region" aria-label={t("today.outNow.map")} />;
}
