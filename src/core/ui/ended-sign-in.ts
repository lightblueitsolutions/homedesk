/**
 * A save or a list that got no usable answer: did the connection drop, or did the sign-in end while
 * the page was open? Then the server sends every request to the sign-in page, and the page would say
 * "check your connection" for ever. So it asks once, and goes to sign-in, which leads back here
 * (DL-6225). True when the page is on its way there.
 */
export async function wentToSignIn(): Promise<boolean> {
  if (typeof window === "undefined" || navigator.onLine === false) return false;
  try {
    const res = await fetch("/api/auth/heartbeat", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: "{}",
      credentials: "same-origin",
      cache: "no-store",
      signal: AbortSignal.timeout(5000),
    });
    if (res.status !== 401) return false;
    const { error, status } = (await res.json().catch(() => ({}))) as Record<string, unknown>;
    // The server could not tell: the sign-in may well be fine, so nobody is sent away.
    if (error === undefined && status === "unknown") return false;
    const { pathname } = window.location;
    const portal = pathname.startsWith("/platform") ? "/platform/sign-in" : "/sign-in";
    window.location.replace(
      error === "company_suspended"
        ? "/suspended"
        : `${portal}?next=${encodeURIComponent(pathname)}`,
    );
    // The page is being left: its button keeps working until then, so no wrong reason flashes up.
    await new Promise((gone) => setTimeout(gone, 10_000));
    return true;
  } catch {
    return false;
  }
}
