/** True when the server now reports a different deployment than the one this page loaded from. */
export function isNewVersion(current: string, remote: string | null | undefined): boolean {
  return Boolean(remote) && remote !== current;
}

export const CURRENT_BUILD_ID = process.env.NEXT_PUBLIC_BUILD_ID ?? "local";
export const VERSION_POLL_MS = 60_000;
