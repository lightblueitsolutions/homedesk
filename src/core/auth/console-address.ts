/**
 * The Product Admin Console's own address: product.admin.console.<domain>, and the same with an
 * environment name in between (standard 8.1 sections 19.1 and 24.1). The console opens only there,
 * and no company page, sign-in or route is ever served there.
 */
export const CONSOLE_PREFIX = "product.admin.console.";

/** The app's inside path for the console. On every other address it is a plain "Not found". */
export const CONSOLE_PATH = "/product-console";

export function isConsoleHost(host: string | null): boolean {
  return (host ?? "").trim().toLowerCase().startsWith(CONSOLE_PREFIX);
}

export const isConsolePath = (path: string): boolean =>
  path === CONSOLE_PATH || path.startsWith(`${CONSOLE_PATH}/`);

/** On every console answer (§24.1, §24.9). Pages add their own Content-Security-Policy. */
export const CONSOLE_HEADERS = {
  "X-Robots-Tag": "noindex, nofollow",
  "Cache-Control": "no-store",
  "Referrer-Policy": "no-referrer",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "Strict-Transport-Security": "max-age=63072000; includeSubDomains",
  "Permissions-Policy": "camera=(), geolocation=(), microphone=()",
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Resource-Policy": "same-origin",
  "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
};

export const consoleText = (text: string, status: number): Response =>
  new Response(text, {
    status,
    headers: { ...CONSOLE_HEADERS, "Content-Type": "text/plain; charset=utf-8" },
  });

export const consoleNotFound = (): Response => consoleText("Not found", 404);
