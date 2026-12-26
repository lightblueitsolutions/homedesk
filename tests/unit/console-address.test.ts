import { describe, expect, it, vi } from "vitest";
import { NextRequest } from "next/server";
import { unstable_doesMiddlewareMatch } from "next/experimental/testing/server";

vi.mock("server-only", () => ({}));
// Without a database address the gatekeeper answers by itself, on any machine.
vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "");

const { proxy, config } = await import("@/proxy");

const visit = (host: string, path: string, method = "GET") =>
  proxy(new NextRequest(`https://${host}${path}`, { method, headers: { host } }));

// Standard 8.1 section 24.1: the console address never serves a company page. The console itself is
// not built yet, so until it is, that address serves nothing at all.
describe("the Product Admin Console address", () => {
  const CONSOLE = "product.admin.console.homedesk.in";

  it.each([
    "/",
    "/sign-in",
    "/platform",
    "/platform/sign-in",
    "/connect-ai",
    "/link/abc",
    "/api/version",
    "/api/cron/file-removals",
    "/api/cron/backup",
    "/api/cron/job-health",
    "/api/health",
  ])("answers a plain 404 for %s", async (path) => {
    const res = await visit(CONSOLE, path);
    expect(res.status).toBe(404);
    expect(res.headers.get("location")).toBeNull();
    expect(res.headers.get("set-cookie")).toBeNull();
    expect(res.headers.get("x-robots-tag")).toBe("noindex, nofollow");
    expect(res.headers.get("cache-control")).toBe("no-store");
    expect(await res.text()).toBe("Not found");
  });

  // The proxy skips pictures and other fixed files on company addresses. On the console address it
  // must run for them too, or the company app answers those paths itself.
  it.each([
    "/manifest.webmanifest",
    "/favicon.ico",
    "/icon.svg",
    "/brand/logo.svg",
    "/fonts/x.woff2",
    "/_next/static/chunks/x.js",
    "/_next/image",
    "/link/abc.png",
    "/anything.png",
    "/",
    "/sign-in",
  ])("the check runs for %s, on this address only where the app needs it", (path) => {
    const runs = (host: string) =>
      unstable_doesMiddlewareMatch({ config, url: `https://${host}${path}`, headers: { host } });
    expect(runs(CONSOLE)).toBe(true);
    expect(runs(`${CONSOLE.toUpperCase()}`)).toBe(true);
    expect(runs("www.homedesk.in")).toBe(path === "/" || path === "/sign-in");
  });

  it("leaves the nightly backup to its own route on the company address", async () => {
    const res = await visit("www.homedesk.in", "/api/cron/backup");
    expect(res.status).toBe(200);
    expect(res.headers.get("location")).toBeNull();
  });

  it("refuses a save as well as a page", async () => {
    expect((await visit(CONSOLE, "/api/auth/sign-in", "POST")).status).toBe(404);
  });

  it("does not depend on capitals, a port or a closing dot", async () => {
    for (const host of [
      "Product.Admin.Console.HomeDesk.in",
      `${CONSOLE}:443`,
      `${CONSOLE}.`,
      "product.admin.console.staging.homedesk.in",
    ])
      expect((await visit(host, "/sign-in")).status).toBe(404);
  });

  it("tells search engines to keep out", async () => {
    const res = await visit(CONSOLE, "/robots.txt");
    expect(res.status).toBe(200);
    expect(await res.text()).toBe("User-agent: *\nDisallow: /\n");
  });

  it.each(["www.homedesk.in", "homedesk.in", "localhost:3000", "product.homedesk.in"])(
    "leaves the company address %s alone",
    async (host) => {
      expect((await visit(host, "/sign-in")).status).not.toBe(404);
    },
  );
});
