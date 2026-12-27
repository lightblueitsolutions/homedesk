"use client";

import { takeKey } from "@/core/idempotency/keyed";
import type { FieldErrorKey } from "../model";

export type PostResult<T> =
  | { ok: true; data: T }
  | {
      ok: false;
      error: FieldErrorKey;
      /** Another order of the same trip that may not go yet (DL-5910). */
      heldUpBy?: { id: string; number: string };
      /** The driver who has this mobile already, when this location can choose them (DL-5926). */
      driver?: { id: string; name: string; vehicle_number: string };
    };

// One-time keys (standard 1.3): one per tap, kept until the server answers, so a second tap or a
// retry after a dropped connection with the same values saves once (DL-2402). Location readings
// carry none: each reading is its own point in time (DL-2406).
/** Sends one field action to the server. A dropped connection is reported, never thrown. */
export async function postField<T = Record<string, unknown>>(
  action:
    | "dispatch"
    | "add_driver"
    | "start"
    | "complete"
    | "tracking_link"
    | "location"
    | "consent"
    | "history_setting",
  body: Record<string, unknown>,
): Promise<PostResult<T>> {
  if (typeof navigator !== "undefined" && navigator.onLine === false)
    return { ok: false, error: "offline" };
  const one = action === "location" ? null : takeKey(`field:${action}`, body);
  const requestKey = one?.key ?? null;
  try {
    const res = await fetch(`/api/field/${action}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(requestKey ? { ...body, requestKey } : body),
      cache: "no-store",
    });
    const json = (await res.json().catch(() => ({}))) as Record<string, unknown>;
    // A clear answer (saved, or refused for a reason): the next tap is a new action.
    one?.answered({ status: res.status, error: json.error });
    if (!res.ok)
      return {
        ok: false,
        error: (json.error as FieldErrorKey) ?? "failed",
        ...(json.heldUpBy ? { heldUpBy: json.heldUpBy as { id: string; number: string } } : {}),
        ...(json.driver
          ? { driver: json.driver as { id: string; name: string; vehicle_number: string } }
          : {}),
      };
    return { ok: true, data: json as T };
  } catch {
    return { ok: false, error: "offline" };
  }
}
