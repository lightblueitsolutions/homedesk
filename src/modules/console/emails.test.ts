import { beforeEach, describe, expect, it, vi } from "vitest";

// Console emails wait in the database and the every-minute job sends them, through the one shared
// email part. Only the database and that part are replaced here.
const send = vi.hoisted(() => vi.fn());
const outbox = vi.hoisted(() => vi.fn());
const pushes = vi.hoisted(() => vi.fn());
const files = vi.hoisted(() => vi.fn());
vi.mock("server-only", () => ({}));
vi.mock("@/core/auth/email", () => ({ sendEmail: send }));
vi.mock("./server/door", () => ({
  outbox,
  newToken: () => "made-up-token",
  hash: (v: string) => `hash of ${v}`,
}));
vi.mock("@/modules/messaging/server/push", () => ({ deliverDuePushes: pushes }));
vi.mock("@/modules/reports/server/make", () => ({ runReportFiles: files }));

import { GET } from "@/app/api/cron/push/route";
import { sendWaitingEmails } from "./server/emails";

const SITE = "https://www.example.test";
const waiting = (...rows: object[]) =>
  outbox.mockImplementation(async (what: string) => (what === "take" ? rows : { outcome: "ok" }));

beforeEach(() => {
  vi.clearAllMocks();
  send.mockResolvedValue({ sent: true });
  pushes.mockResolvedValue(3);
  files.mockResolvedValue({ made: 2 });
  vi.stubEnv("SUPABASE_SECRET_KEY", "a-made-up-key-for-this-test");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://database.example.test");
  vi.stubEnv("CRON_SECRET", "a-made-up-secret-for-this-test");
});

describe("waiting console emails", () => {
  it("a set-up email carries a fresh link; the database gets only its hash", async () => {
    waiting({ id: "1", kind: "setup", details: null, to: "one@example.test" });
    expect(await sendWaitingEmails(SITE)).toBe(1);
    const text = send.mock.calls[0]![0].text as string;
    expect(text).toContain("https://product.admin.console.example.test/set-up#made-up-token");
    expect(outbox.mock.calls).toEqual([
      ["take"],
      ["link", "1", "hash of made-up-token"],
      ["sent", "1"],
    ]);
  });

  it("a lock email goes to every Product Admin, and only the one that fails stays waiting", async () => {
    const lock = { kind: "lock", details: { ip: "198.18.0.1", at: "2026-12-26T01:02:03Z" } };
    waiting(
      { id: "2", ...lock, to: "one@example.test" },
      { id: "3", ...lock, to: "two@example.test" },
    );
    send.mockResolvedValueOnce({ sent: true }).mockResolvedValueOnce({ sent: false });
    expect(await sendWaitingEmails(SITE)).toBe(1);
    expect(send.mock.calls.map((c) => c[0].to)).toEqual(["one@example.test", "two@example.test"]);
    expect(send.mock.calls[0]![0].text).toContain("26 Dec 2026, 01:02 UTC");
    const [ended] = [outbox.mock.calls.filter(([what]) => what !== "take")];
    expect(ended).toEqual([
      ["sent", "2"],
      ["failed", "3"],
    ]);
  });
});

describe("many waiting emails", () => {
  it("leave at most 5 a second: the email service takes 10, and staff codes use it too", async () => {
    vi.useFakeTimers();
    waiting(
      ...Array.from({ length: 12 }, (_, n) => ({ id: `${n}`, kind: "lock", to: `${n}@a.test` })),
    );
    // The first never answers in time: it holds up none of the others.
    send.mockReturnValueOnce(new Promise((done) => setTimeout(() => done({ sent: true }), 9000)));
    const all = sendWaitingEmails(SITE);
    const sent = [];
    for (const ms of [0, 1000, 1000]) {
      await vi.advanceTimersByTimeAsync(ms);
      sent.push(send.mock.calls.length);
    }
    expect(sent).toEqual([5, 10, 12]);
    await vi.advanceTimersByTimeAsync(9000);
    expect(await all).toBe(12);
    vi.useRealTimers();
  });
});

describe("the every-minute job", () => {
  const run = (secret: string) =>
    GET(new Request(`${SITE}/api/cron/push`, { headers: { authorization: `Bearer ${secret}` } }));

  it("sends the emails and the phone alerts", async () => {
    waiting({ id: "3", kind: "backup_code", details: null, to: "one@example.test" });
    const res = await run("a-made-up-secret-for-this-test");
    expect(await res.json()).toEqual({ sent: 3, emails: 1, files: { made: 2 } });
  });

  it("an email fault never holds up the phone alerts", async () => {
    outbox.mockRejectedValue(new Error("database away"));
    const res = await run("a-made-up-secret-for-this-test");
    expect(await res.json()).toEqual({ sent: 3, emails: 0, files: { made: 2 } });
  });

  it("the phone alerts never wait for the emails", async () => {
    waiting({ id: "4", kind: "backup_code", details: null, to: "one@example.test" });
    let sendNow: (v: object) => void = () => undefined;
    send.mockReturnValue(new Promise((done) => (sendNow = done)));
    const answer = run("a-made-up-secret-for-this-test");
    await vi.waitFor(() => expect(pushes).toHaveBeenCalled());
    sendNow({ sent: true });
    expect(await (await answer).json()).toEqual({ sent: 3, emails: 1, files: { made: 2 } });
  });

  it("a fault in the report files, or a missing server key, never holds up the others", async () => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    waiting({ id: "5", kind: "backup_code", details: null, to: "one@example.test" });
    files.mockRejectedValue(new Error("storage away"));
    let res = await run("a-made-up-secret-for-this-test");
    expect(await res.json()).toEqual({ sent: 3, emails: 1, files: null });
    vi.stubEnv("SUPABASE_SECRET_KEY", "");
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "");
    res = await run("a-made-up-secret-for-this-test");
    expect(await res.json()).toEqual({ sent: 3, emails: 1, files: null });
  });

  it("a report file is made only once the alerts and emails are out, and also when they fail", async () => {
    vi.spyOn(console, "error").mockImplementation(() => undefined);
    waiting();
    let alertsOut: (n: number) => void = () => undefined;
    pushes.mockReturnValueOnce(new Promise((done) => (alertsOut = done)));
    const answer = run("a-made-up-secret-for-this-test");
    await vi.waitFor(() => expect(pushes).toHaveBeenCalled());
    await new Promise((done) => setTimeout(done, 20));
    expect(files).not.toHaveBeenCalled();
    alertsOut(3);
    await answer;
    expect(files).toHaveBeenCalledTimes(1);
    pushes.mockRejectedValueOnce(new Error("push away"));
    await run("a-made-up-secret-for-this-test").catch(() => undefined);
    expect(files).toHaveBeenCalledTimes(2);
  });

  it("nobody without the job's secret starts it", async () => {
    expect((await run("wrong")).status).toBe(403);
    expect(outbox).not.toHaveBeenCalled();
    expect(pushes).not.toHaveBeenCalled();
  });
});
