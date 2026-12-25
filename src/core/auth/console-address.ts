/**
 * The Product Admin Console's own address: product.admin.console.<domain>, and the same with an
 * environment name in between (standard 8.1 sections 19.1 and 24.1). It is a reserved address: no
 * company page, sign-in or route is ever served on it.
 */
const CONSOLE_HOST = /^product\.admin\.console\./;

export function isConsoleHost(host: string | null): boolean {
  return CONSOLE_HOST.test((host ?? "").trim().toLowerCase());
}

const HEADERS = {
  "Content-Type": "text/plain; charset=utf-8",
  "X-Robots-Tag": "noindex, nofollow",
  "Cache-Control": "no-store",
  "Referrer-Policy": "no-referrer",
};

/** The console is not built yet: its address answers "Not found", and asks search engines out. */
export function closedConsole(path: string): Response {
  return path === "/robots.txt"
    ? new Response("User-agent: *\nDisallow: /\n", { headers: HEADERS })
    : new Response("Not found", { status: 404, headers: HEADERS });
}
