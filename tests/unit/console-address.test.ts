import { describe, expect, it, vi } from "vitest";
import { NextRequest } from "next/server";

vi.mock("server-only", () => ({}));

const { proxy } = await import("@/proxy");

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
  ])("answers a plain 404 for %s", async (path) => {
    const res = await visit(CONSOLE, path);
    expect(res.status).toBe(404);
    expect(res.headers.get("location")).toBeNull();
    expect(res.headers.get("set-cookie")).toBeNull();
    expect(res.headers.get("x-robots-tag")).toBe("noindex, nofollow");
    expect(res.headers.get("cache-control")).toBe("no-store");
    expect(await res.text()).toBe("Not found");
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
