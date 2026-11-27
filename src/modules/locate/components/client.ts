"use client";

import { locateErrorKey, type LocateResult } from "../model";

/** One staff location action. A dropped connection is reported, never thrown. */
export async function postLocate<T = Record<string, unknown>>(
  action: "new_link" | "attach" | "set_point" | "revoke" | "save_settings" | "status" | "job",
  body: Record<string, unknown>,
): Promise<LocateResult<T>> {
  if (typeof navigator !== "undefined" && navigator.onLine === false)
    return { ok: false, error: "offline" };
  try {
    const res = await fetch(`/api/locate/${action}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
      cache: "no-store",
    });
    const json = (await res.json().catch(() => ({}))) as Record<string, unknown>;
    if (!res.ok) return { ok: false, error: locateErrorKey(json.error as string) };
    return { ok: true, data: json as T };
  } catch {
    return { ok: false, error: "offline" };
  }
}
