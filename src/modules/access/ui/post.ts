// Sends a small JSON request to one of HomeDesk's own routes and reads the JSON answer.
export async function postJson(
  url: string,
  body: Record<string, unknown>,
): Promise<{ ok: boolean; status: number; data: Record<string, unknown> }> {
  try {
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
      credentials: "same-origin",
      cache: "no-store",
    });
    const data = (await res.json().catch(() => ({}))) as Record<string, unknown>;
    return { ok: res.ok, status: res.status, data };
  } catch {
    return { ok: false, status: 0, data: { error: "unavailable" } };
  }
}

export function errorKey(data: Record<string, unknown>, fallback = "unavailable"): string {
  return typeof data.error === "string" && /^[a-z_]+$/.test(data.error) ? data.error : fallback;
}
