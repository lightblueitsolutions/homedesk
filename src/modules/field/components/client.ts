"use client";

import type { FieldErrorKey } from "../model";

export type PostResult<T> = { ok: true; data: T } | { ok: false; error: FieldErrorKey };

/** Sends one field action to the server. A dropped connection is reported, never thrown. */
export async function postField<T = Record<string, unknown>>(
  action:
    | "dispatch"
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
  try {
    const res = await fetch(`/api/field/${action}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
      cache: "no-store",
    });
    const json = (await res.json().catch(() => ({}))) as Record<string, unknown>;
    if (!res.ok) return { ok: false, error: (json.error as FieldErrorKey) ?? "failed" };
    return { ok: true, data: json as T };
  } catch {
    return { ok: false, error: "offline" };
  }
}
