import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import * as Sentry from "@sentry/nextjs";
import { sentryOptions } from "@/core/monitoring/sentry-options";

vi.mock("server-only", () => ({}));
const rpc = vi.fn();
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

// A stand-in for Sentry's own server, so the real SDK decides what "accepted" means.
let sentry: Server;
let answer = 200;
let refuse = "";
let received: string[] = [];
beforeAll(async () => {
  sentry = createServer((req, res) => {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      received.push(...[...body.matchAll(/"message":"([^"]+)"/g)].map((m) => m[1] ?? ""));
      res.writeHead(refuse && body.includes(refuse) ? 500 : answer).end("{}");
    });
  });
  await new Promise<void>((ok) => sentry.listen(0, "127.0.0.1", ok));
});
afterAll(() => sentry.close());

const failure = {
  id: "00000000-0000-4000-8000-000000000001",
  job: "homedesk-every-minute",
  part: "auto_close",
  code: "P0001",
  times: 3,
};
const call = async (secret = "s3cret") => {
  const { GET } = await import("@/app/api/cron/job-health/route");
  return GET(
    new Request("https://x.example/api/cron/job-health", {
      headers: { authorization: `Bearer ${secret}` },
    }),
  );
};
const report = (failures: unknown[], notices: string[]) =>
  rpc.mockImplementation((name: string) =>
    Promise.resolve({
      data: name === "job_health_report" ? { failures, notices } : null,
      error: null,
    }),
  );
const marked = () => rpc.mock.calls.find((c) => c[0] === "job_health_reported")?.[1];

beforeEach(() => {
  answer = 200;
  refuse = "";
  received = [];
  const dsn = `http://key@127.0.0.1:${(sentry.address() as AddressInfo).port}/1`;
  // A fresh client each time: a refusal makes the SDK hold back later reports, and init() keeps
  // the client it already has.
  Sentry.getCurrentScope().setClient(undefined);
  // The app's own settings, add-ons included: one of them drops a report equal to the one before.
  Sentry.init({ ...sentryOptions(dsn), dsn });
  vi.stubEnv("SENTRY_DSN", dsn);
  vi.stubEnv("CRON_SECRET", "s3cret");
  vi.stubEnv("PUSH_PROVIDER", "");
  vi.stubEnv("VAPID_PRIVATE_KEY", "");
  vi.stubEnv("VAPID_PUBLIC_KEY", "");
  vi.stubEnv("NEXT_PUBLIC_VAPID_PUBLIC_KEY", "");
});
afterEach(() => {
  vi.unstubAllEnvs();
  rpc.mockReset();
});

describe("scheduled job check (audit MON-02, DL-5213)", () => {
  it("refuses anyone without the scheduler's secret, and everyone when none is set", async () => {
    expect((await call("wrong")).status).toBe(403);
    vi.stubEnv("CRON_SECRET", "");
    expect((await call("")).status).toBe(403);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("reports failures and late jobs, then marks what Sentry accepted", async () => {
    report([failure], ["late:homedesk-auto-vip"]);
    expect(await (await call()).json()).toEqual({ failures: 1, notices: 1, sent: true });
    expect(received.sort()).toEqual([
      "Scheduled job failed: homedesk-every-minute / auto_close (P0001)",
      "Scheduled job is late: homedesk-auto-vip",
    ]);
    expect(marked()).toEqual({
      p_failures: [{ id: failure.id, times: 3 }],
      p_notices: ["late:homedesk-auto-vip"],
      p_all: true,
    });
  });

  it.each([429, 500, 403])("keeps everything for next time when Sentry answers %i", async (s) => {
    answer = s;
    report([failure], ["late:homedesk-auto-vip"]);
    expect((await (await call()).json()).sent).toBe(false);
    expect(marked()).toEqual({ p_failures: [], p_notices: [], p_all: false });
  });

  it("sends one report when several companies fail the same way, and marks them all", async () => {
    const companies = [1, 2, 3].map((n) => ({ ...failure, id: `${failure.id.slice(0, -1)}${n}` }));
    report(companies, []);
    expect(await (await call()).json()).toEqual({ failures: 3, notices: 0, sent: true });
    expect(received).toHaveLength(1);
    expect(marked()?.p_failures).toHaveLength(3);
  });

  it("sends the same report again each time it is due", async () => {
    for (let run = 1; run <= 3; run++) {
      rpc.mockReset();
      report([failure], []);
      expect((await (await call()).json()).sent).toBe(true);
      expect(received).toHaveLength(run);
      expect(marked()?.p_failures).toHaveLength(1);
    }
  });

  it("is not fooled by another error that Sentry accepts while a report is refused", async () => {
    refuse = "Scheduled job failed";
    report([failure], []);
    const run = call();
    Sentry.captureMessage("Something else went wrong");
    expect((await (await run).json()).sent).toBe(false);
    await Sentry.flush(2000);
    expect(received).toContain("Something else went wrong");
    expect(marked()).toEqual({ p_failures: [], p_notices: [], p_all: false });
  });

  it("keeps everything when Sentry is switched off", async () => {
    vi.stubEnv("SENTRY_DSN", "");
    report([failure], []);
    expect((await (await call()).json()).sent).toBe(false);
    expect(marked()).toMatchObject({ p_failures: [], p_all: false });
  });

  it("is healthy when there is nothing to report", async () => {
    report([], []);
    await call();
    expect(marked()).toEqual({ p_failures: [], p_notices: [], p_all: true });
  });

  it("reports that the database could not be read", async () => {
    rpc.mockResolvedValue({ data: null, error: { code: "57P01" } });
    expect((await call()).status).toBe(500);
    expect(received[0]).toContain("could not read the database (unreadable:57P01)");
  });

  it("hands half-finished push settings to the database, which decides when to repeat them", async () => {
    vi.stubEnv("VAPID_PRIVATE_KEY", "only-one-key");
    report([], ["push-setup"]);
    await call();
    expect(rpc.mock.calls[0]).toEqual(["job_health_report", { p_notices: ["push-setup"] }]);
    expect(received[0]).toContain("half set up");
  });
});

describe("uptime check (audit MON-01, DL-5214)", () => {
  const health = async (result: unknown) => {
    vi.resetModules();
    rpc.mockReset();
    rpc.mockReturnValue({ abortSignal: () => result });
    const { GET } = await import("@/app/api/health/route");
    const first = await GET();
    await GET();
    expect(rpc).toHaveBeenCalledTimes(1);
    return { status: first.status, body: await first.json() };
  };

  it("is well only when the database, its scheduler and the reports are", async () => {
    const well = { scheduler: true, reports: true };
    expect(await health(Promise.resolve({ data: well, error: null }))).toEqual({
      status: 200,
      body: { ok: true, database: true, ...well },
    });
    for (const data of [
      { ...well, scheduler: false },
      { ...well, reports: false },
    ])
      expect((await health(Promise.resolve({ data, error: null }))).status).toBe(503);
    expect(
      (await health(Promise.resolve({ data: null, error: { code: "57P03" } }))).body,
    ).toMatchObject({ ok: false, database: false });
    expect((await health(Promise.reject(new Error("timed out")))).status).toBe(503);
  });
});
