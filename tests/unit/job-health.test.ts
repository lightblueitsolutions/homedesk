import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
const rpc = vi.fn();
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));
const captureMessage = vi.fn();
const flush = vi.fn();
vi.mock("@sentry/nextjs", () => ({ captureMessage, flush }));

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

beforeEach(() => {
  vi.stubEnv("CRON_SECRET", "s3cret");
  vi.stubEnv("SENTRY_DSN", "https://key@example.ingest.sentry.io/1");
  vi.stubEnv("VAPID_PRIVATE_KEY", "");
  vi.stubEnv("VAPID_PUBLIC_KEY", "");
  vi.stubEnv("NEXT_PUBLIC_VAPID_PUBLIC_KEY", "");
  flush.mockResolvedValue(true);
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.resetModules();
  for (const m of [rpc, captureMessage, flush]) m.mockReset();
});

describe("scheduled job check (audit MON-02, DL-5213)", () => {
  it("refuses anyone without the scheduler's secret, and everyone when none is set", async () => {
    expect((await call("wrong")).status).toBe(403);
    vi.stubEnv("CRON_SECRET", "");
    expect((await call("")).status).toBe(403);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("reports failures and late jobs, then marks the failures as sent", async () => {
    rpc.mockResolvedValueOnce({
      data: { failures: [failure], late: [{ job: "homedesk-auto-vip", last_good_at: null }] },
      error: null,
    });
    rpc.mockResolvedValueOnce({ data: 1, error: null });
    expect(await (await call()).json()).toEqual({ failures: 1, late: 1, sent: true });
    expect(captureMessage.mock.calls).toEqual([
      [
        "Scheduled job failed: homedesk-every-minute / auto_close (P0001)",
        {
          level: "error",
          fingerprint: ["job-failed", "homedesk-every-minute", "auto_close", "P0001"],
        },
      ],
      [
        "Scheduled job is late: homedesk-auto-vip",
        { level: "error", fingerprint: ["job-late", "homedesk-auto-vip"] },
      ],
    ]);
    expect(rpc).toHaveBeenLastCalledWith("job_failures_reported", {
      p_rows: [{ id: failure.id, times: 3 }],
    });
  });

  it("keeps failures for next time when Sentry did not take them or is off", async () => {
    rpc.mockResolvedValue({ data: { failures: [failure], late: [] }, error: null });
    flush.mockResolvedValue(false);
    expect((await (await call()).json()).sent).toBe(false);
    vi.stubEnv("SENTRY_DSN", "");
    expect((await (await call()).json()).sent).toBe(false);
    expect(rpc.mock.calls.map((c) => c[0])).toEqual(["job_health_report", "job_health_report"]);
  });

  it("reports that the database could not be read", async () => {
    rpc.mockResolvedValue({ data: null, error: { code: "57P01" } });
    expect((await call()).status).toBe(500);
    expect(captureMessage.mock.calls[0]?.[0]).toContain("could not read the database (57P01)");
  });

  it("reports half-finished push settings", async () => {
    vi.stubEnv("VAPID_PRIVATE_KEY", "only-one-key");
    rpc.mockResolvedValue({ data: { failures: [], late: [] }, error: null });
    await call();
    expect(captureMessage.mock.calls[0]?.[0]).toContain("half set up");
  });
});

describe("uptime check (audit MON-01, DL-5214)", () => {
  const health = async (answer: unknown) => {
    vi.resetModules();
    rpc.mockReturnValue({ abortSignal: () => answer });
    const { GET } = await import("@/app/api/health/route");
    const first = await GET();
    await GET();
    return { status: first.status, body: await first.json() };
  };

  it("is well only when the database, its scheduler and the reports are", async () => {
    expect(
      await health(Promise.resolve({ data: { scheduler: true, reports: true }, error: null })),
    ).toEqual({
      status: 200,
      body: { ok: true, database: true, scheduler: true, reports: true },
    });
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(
      (await health(Promise.resolve({ data: { scheduler: false, reports: true }, error: null })))
        .status,
    ).toBe(503);
    expect(
      (await health(Promise.resolve({ data: null, error: { code: "57P03" } }))).body,
    ).toMatchObject({ ok: false, database: false });
    expect((await health(Promise.reject(new Error("timed out")))).status).toBe(503);
  });
});
