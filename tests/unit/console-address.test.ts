import { afterEach, describe, expect, it, vi } from "vitest";
import { NextRequest } from "next/server";
import { unstable_doesMiddlewareMatch } from "next/experimental/testing/server";

vi.mock("server-only", () => ({}));
// Without a database address the gatekeeper answers by itself, on any machine.
vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "");

// The database's answers for the signed-in pages below.
const asked: string[] = [];
let fault: Error | null = null;
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({
    rpc: async (door: string) => {
      asked.push(door);
      if (fault) throw fault;
      return {
        data: {
          status: "open",
          fresh: false,
          product_id: "-",
          entries: [],
          page: 1,
          page_size: 50,
          total: 0,
        },
        error: null,
      };
    },
  }),
}));

const { proxy, config } = await import("@/proxy");
const { GET, POST } = await import("@/app/product-console/[[...path]]/route");

const CONSOLE = "product.admin.console.homedesk.in";
const visit = (host: string, path: string, method = "GET") =>
  proxy(new NextRequest(`https://${host}${path}`, { method, headers: { host } }));
const inside = (host: string, path: string[], method: "GET" | "POST" = "GET") =>
  (method === "GET" ? GET : POST)(
    new NextRequest(`https://${host}/product-console/${path.join("/")}`, {
      method,
      headers: { host },
    }),
    { params: Promise.resolve({ path }) },
  );

async function plain404(res: Response) {
  expect(res.status).toBe(404);
  expect(res.headers.get("location")).toBeNull();
  expect(res.headers.get("set-cookie")).toBeNull();
  expect(res.headers.get("x-robots-tag")).toBe("noindex, nofollow");
  expect(res.headers.get("cache-control")).toBe("no-store");
  expect(await res.text()).toBe("Not found");
}

afterEach(() => {
  asked.length = 0;
  fault = null;
  vi.unstubAllEnvs();
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "");
});

// Standard 8.1 section 24.1: the console opens only on its own address, and nothing else opens there.
describe("the Product Admin Console address", () => {
  it.each([
    "/",
    "/sign-in",
    "/platform",
    "/connect-ai",
    "/link/abc",
    "/api/version",
    "/manifest.webmanifest",
    "/api/cron/backup",
    "/api/health",
  ])("every path on it goes to the console alone, never to a company page: %s", async (path) => {
    const res = await visit(CONSOLE, path);
    expect(new URL(res.headers.get("x-middleware-rewrite")!).pathname).toBe(
      `/product-console${path === "/" ? "" : path}`,
    );
    expect(res.headers.get("location")).toBeNull();
  });

  it.each([
    "platform",
    "platform/sign-in",
    "connect-ai",
    "link/abc",
    "api/version",
    "api/auth/sign-in",
    "api/cron/file-removals",
    "api/cron/backup",
    "api/cron/job-health",
    "api/health",
    "manifest.webmanifest",
    "sw.js",
    "product-console",
    "product-console/sign-in",
  ])("the console answers a plain 404 for the company path /%s", async (path) => {
    await plain404(await inside(CONSOLE, path.split("/")));
    await plain404(await inside(CONSOLE, path.split("/"), "POST"));
  });

  it.each(["www.homedesk.in", "homedesk.in", "localhost:3000", "homedesk-gray.vercel.app"])(
    "the console's own pages are a plain 404 on %s",
    async (host) => {
      await plain404((await visit(host, "/product-console")) as Response);
      await plain404((await visit(host, "/product-console/sign-in", "POST")) as Response);
      // Even when the gatekeeper did not run (a path it skips), the page checks the address itself.
      await plain404(await inside(host, ["sign-in"]));
      await plain404(await inside(host, []));
      await plain404(await inside(host, ["sign-in"], "POST"));
    },
  );

  it("a preview build never serves the console", async () => {
    vi.stubEnv("VERCEL_ENV", "preview");
    await plain404(await inside(CONSOLE, ["sign-in"]));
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

  it.each(["PUT", "DELETE", "PATCH", "OPTIONS"])(
    "every other way of asking is a plain 404 on it: %s",
    async (method) => {
      await plain404((await visit(CONSOLE, "/sign-in", method)) as Response);
      await plain404((await visit(CONSOLE, "/", method)) as Response);
    },
  );

  it.each(["/%70roduct-console", "/%70roduct%2Dconsole/sign-in", "/product-console/%zz"])(
    "the console's own pages written in another way are a plain 404 on the company address: %s",
    async (path) => {
      await plain404((await visit("www.homedesk.in", path)) as Response);
    },
  );

  it("answers a HEAD request as it answers a page, and saves nothing", async () => {
    const res = await GET(
      new NextRequest(`https://${CONSOLE}/product-console/activity`, {
        method: "HEAD",
        headers: { host: CONSOLE, cookie: "__Host-console=made-up" },
      }),
      { params: Promise.resolve({ path: ["activity"] }) },
    );
    expect(res.status).toBe(200);
    expect(asked).toEqual(["console_read"]);
  });

  it("puts the console's headers on whatever the server answers by itself there", async () => {
    const { default: next } = await import("../../next.config");
    const all = await next.headers!();
    const own = all.find((h) => h.has?.some((c) => c.type === "host"))!;
    expect(own.source).toBe("/:path*");
    const set = Object.fromEntries(own.headers.map((h) => [h.key, h.value]));
    expect(set).toMatchObject({
      "X-Robots-Tag": "noindex, nofollow",
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "X-Frame-Options": "DENY",
    });
    // Two different policies on one page would block the page's own style: the pages send theirs.
    expect(set).not.toHaveProperty("Content-Security-Policy");
  });

  it("writes down only the kind of a fault, never its words", async () => {
    const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
    fault = new TypeError("what was typed");
    const res = await GET(
      new NextRequest(`https://${CONSOLE}/product-console/activity`, {
        headers: { host: CONSOLE, cookie: "__Host-console=made-up" },
      }),
      { params: Promise.resolve({ path: ["activity"] }) },
    );
    expect(res.status).toBe(503);
    expect(log.mock.calls).toEqual([
      [JSON.stringify({ event: "console.page.failed", kind: "TypeError" })],
    ]);
    log.mockRestore();
  });

  it("leaves the nightly backup to its own route on the company address", async () => {
    const res = await visit("www.homedesk.in", "/api/cron/backup");
    expect(res.status).toBe(200);
    expect(res.headers.get("location")).toBeNull();
  });

  it("does not depend on capitals, a port or a closing dot", async () => {
    for (const host of [
      "Product.Admin.Console.HomeDesk.in",
      `${CONSOLE}:443`,
      `${CONSOLE}.`,
      "product.admin.console.staging.homedesk.in",
    ])
      expect((await visit(host, "/sign-in")).headers.get("x-middleware-rewrite")).toContain(
        "/product-console/sign-in",
      );
  });

  it("tells search engines to keep out", async () => {
    const res = await inside(CONSOLE, ["robots.txt"]);
    expect(res.status).toBe(200);
    expect(await res.text()).toBe("User-agent: *\nDisallow: /\n");
    expect(res.headers.get("x-robots-tag")).toBe("noindex, nofollow");
  });

  it("the sign-in page carries every protection header of section 24.9, and nothing from outside", async () => {
    const res = await inside(CONSOLE, ["sign-in"]);
    expect(res.status).toBe(200);
    const csp = res.headers.get("content-security-policy")!;
    for (const part of [
      "default-src 'none'",
      "frame-ancestors 'none'",
      "base-uri 'none'",
      "form-action 'self'",
    ])
      expect(csp).toContain(part);
    expect(csp).not.toMatch(/https?:|\*|unsafe/);
    expect(res.headers.get("cache-control")).toBe("no-store");
    expect(res.headers.get("referrer-policy")).toBe("no-referrer");
    expect(res.headers.get("x-robots-tag")).toBe("noindex, nofollow");
    const page = await res.text();
    expect(page).not.toMatch(/<(img|link|iframe|svg)\b|src=|https?:/);
    expect(page).toMatch(/name="email"[\s\S]*name="product_id"[\s\S]*name="password"/);
    // Nothing else to press: no reset, no "remember me", no other way in (§24.4).
    expect(page.match(/<a\b/g)).toBeNull();
  });

  it("refuses a form sent from another site", async () => {
    const res = await POST(
      new NextRequest(`https://${CONSOLE}/product-console/sign-in`, {
        method: "POST",
        headers: { host: CONSOLE, "sec-fetch-site": "cross-site", origin: "https://evil.example" },
        body: new URLSearchParams({ email: "a@b.c" }),
      }),
      { params: Promise.resolve({ path: ["sign-in"] }) },
    );
    expect(res.status).toBe(403);
  });

  it.each(["www.homedesk.in", "homedesk.in", "localhost:3000", "product.homedesk.in"])(
    "leaves the company address %s alone",
    async (host) => {
      expect((await visit(host, "/sign-in")).status).not.toBe(404);
    },
  );
});
