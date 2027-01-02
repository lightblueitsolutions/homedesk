import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const runBackup = vi.fn();
const testNewestBackup = vi.fn();
vi.mock("@/core/auth/cron", () => ({ isScheduler: (r: Request) => r.headers.has("x-scheduler") }));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({}) }));
vi.mock("@/core/backup/run", () => ({ runBackup, lastNight: () => new Date() }));
vi.mock("@/core/backup/load-test", () => ({ testNewestBackup }));
vi.mock("@/core/backup/store", () => ({ blobStore: () => ({}) }));
vi.mock("@/core/backup/setup", () => ({
  backupSetup: () => ({
    databaseUrl: "postgresql://x",
    token: "t",
    openers: { passphrase: "a passphrase", publicKeys: [] },
  }),
}));

const call = async (scheduler = true) => {
  const { GET } = await import("@/app/api/cron/backup/route");
  return GET(
    new Request("https://x.example/api/cron/backup", {
      headers: scheduler ? { "x-scheduler": "1" } : {},
    }),
  );
};

describe("the hourly backup call (DL-5230, DL-5269)", () => {
  beforeEach(() => {
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://x.example");
    runBackup.mockReset();
    testNewestBackup.mockReset().mockResolvedValue({ tables: 3, rows: 9, links: 2, place: "n" });
  });

  it("loads the copy after a good backup, and also when the night was already good", async () => {
    for (const done of [{ ok: true, rows: 9 }, null]) {
      runBackup.mockResolvedValueOnce(done);
      expect(await (await call()).json()).toMatchObject({ loaded: { tables: 3, rows: 9 } });
    }
    expect(testNewestBackup).toHaveBeenCalledTimes(2);
    expect(testNewestBackup.mock.calls[0]![0]).toMatchObject({ passphrase: "a passphrase" });
  });

  it("reports a copy that is not proven, and does not load after a backup that is not complete", async () => {
    runBackup.mockResolvedValueOnce(null);
    testNewestBackup.mockRejectedValueOnce(new Error("not proven"));
    await expect(call()).rejects.toThrow("not proven");
    testNewestBackup.mockClear();
    runBackup.mockResolvedValueOnce({ ok: false, filesWaiting: 2 });
    await expect(call()).rejects.toThrow("2 stored files");
    expect(testNewestBackup).not.toHaveBeenCalled();
  });

  it("answers nobody but the scheduler", async () => {
    expect((await call(false)).status).toBe(403);
    expect(runBackup).not.toHaveBeenCalled();
  });
});
