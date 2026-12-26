// Sends a small JSON request to one of HomeDesk's own routes and reads the JSON answer.
// The host's firewall can answer in the route's place when an address tries too often (429, not our
// JSON): that reads as "wait_a_minute", the key the route's own limit uses (DL-5261).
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
    const answer: unknown = await res.json().catch(() => null);
    const data = (answer && typeof answer === "object" ? answer : {}) as Record<string, unknown>;
    if (res.status === 429 && typeof data.error !== "string" && url.startsWith("/api/auth/"))
      data.error = "wait_a_minute";
    return { ok: res.ok, status: res.status, data };
  } catch {
    return { ok: false, status: 0, data: { error: "unavailable" } };
  }
}

export function errorKey(data: Record<string, unknown>, fallback = "unavailable"): string {
  return typeof data.error === "string" && /^[a-z_]+$/.test(data.error) ? data.error : fallback;
}
