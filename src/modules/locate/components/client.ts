"use client";

import { takeKey } from "@/core/idempotency/keyed";
import { locateErrorKey, type LocateResult } from "../model";

/** One staff location action. A dropped connection is reported, never thrown. */
export async function postLocate<T = Record<string, unknown>>(
  action: "new_link" | "attach" | "set_point" | "revoke" | "save_settings" | "status" | "job",
  body: Record<string, unknown>,
): Promise<LocateResult<T>> {
  if (typeof navigator !== "undefined" && navigator.onLine === false)
    return { ok: false, error: "offline" };
  // Saves carry a one-time key (standard 1.3, DL-2402); the two reads do not need one.
  const one = action === "status" || action === "job" ? null : takeKey(`locate:${action}`, body);
  try {
    const res = await fetch(`/api/locate/${action}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(one ? { ...body, requestKey: one.key } : body),
      cache: "no-store",
    });
    const json = (await res.json().catch(() => ({}))) as Record<string, unknown>;
    one?.answered({ status: res.status, error: json.error });
    if (!res.ok) return { ok: false, error: locateErrorKey(json.error as string) };
    return { ok: true, data: json as T };
  } catch {
    return { ok: false, error: "offline" };
  }
}
