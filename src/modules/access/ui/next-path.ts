/**
 * Where to go after signing in. The code step always wins. Otherwise the page the person first
 * asked for, only if it is a plain path on this site (never another website, an API route or a
 * sign-in page); else the server's landing page.
 */
export function safeNext(serverNext: string, wanted?: string): string {
  if (serverNext.includes("/code")) return serverNext;
  if (
    wanted &&
    /^\/(?![/\\])[A-Za-z0-9/_-]*$/.test(wanted) &&
    !wanted.startsWith("/sign-in") &&
    !wanted.startsWith("/platform/sign-in") &&
    !wanted.startsWith("/api/") &&
    !wanted.startsWith("/link/")
  )
    return wanted;
  return serverNext;
}
