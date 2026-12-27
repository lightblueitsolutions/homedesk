import { beforeEach, describe, expect, it, vi } from "vitest";

// The full company download's own route: only a signed-in Super Admin, the proof goes to the
// database with a one-time key, a code never comes back to the browser, and the link is short.
const rpc = vi.fn();
const createSignedUrl = vi.fn();
const emailCode = vi.fn();
const making = vi.fn();
const afterWork: Array<() => unknown> = [];
let access: unknown = null;
let mayAskCode = true;
let maySignIn = true;

vi.mock("server-only", () => ({}));
vi.mock("next/server", async (load) => ({
  ...(await load<typeof import("next/server")>()),
  after: (work: () => unknown) => afterWork.push(work),
}));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => access }));
vi.mock("@/core/auth/email", () => ({ isEmailConfigured: () => true }));
vi.mock("@/core/auth/sign-in", () => ({
  currentSessionId: async () => "session-1",
  emailCode: (...a: unknown[]) => emailCode(...a),
}));
vi.mock("@/core/auth/request", () => ({
  isSameOrigin: (r: Request) => r.headers.get("origin") !== "https://other.test",
  visitorIp: () => "198.18.0.1",
  deviceLabel: () => "Test",
  visitorPlace: () => null,
}));
vi.mock("@/core/auth/throttle", () => ({
  signInAttempts: { allow: () => maySignIn },
  codeRequests: { allow: () => mayAskCode },
  passwordChecks: { run: (work: () => unknown) => work() },
}));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc, storage: { from: () => ({ createSignedUrl }) } }),
  userClient: async () => ({ rpc }),
}));
vi.mock("@/modules/reports/server/make", () => ({
  makeReportFile: (...a: unknown[]) => making(...a),
}));

const { GET, POST } = await import("./route");
const FILE = "00000000-0000-4000-8000-000000000001";
const KEY = "00000000-0000-4000-8000-00000000000a";
const post = (body: Record<string, unknown>, origin = "https://homedesk.test") =>
  POST(
    new Request("https://homedesk.test/api/export/company", {
      method: "POST",
      headers: { origin, "content-type": "application/json" },
      body: JSON.stringify({ requestKey: KEY, ...body }),
    }),
  );
const answers = (data: unknown, hint?: string) =>
  rpc.mockResolvedValue({ data, error: hint ? { hint, message: hint } : null });
const sent = () => JSON.stringify(rpc.mock.calls[0]);

beforeEach(() => {
  for (const f of [rpc, createSignedUrl, emailCode, making]) f.mockReset();
  afterWork.length = 0;
  mayAskCode = true;
  maySignIn = true;
  access = { kind: "staff", isOwner: true, username: "asha", company: "Asha & Sons (Kochi)" };
});

describe("who may ask", () => {
  it("refuses everybody else before the database is asked", async () => {
    for (const [who, status] of [
      [null, 401],
      [{ kind: "platform", platformRole: "super_admin" }, 401],
      [{ kind: "staff", isOwner: false }, 403],
    ] as const) {
      access = who;
      expect((await post({ action: "ask", password: "x" })).status).toBe(status);
    }
    expect((await post({ action: "ask", password: "x" }, "https://other.test")).status).toBe(403);
    expect(rpc).not.toHaveBeenCalled();
  });
  it("gives the state only as the database lets this person see it", async () => {
    rpc.mockResolvedValue({ data: null, error: { code: "42501" } });
    expect((await GET()).status).toBe(403);
    access = null;
    expect((await GET()).status).toBe(401);
  });
});

describe("asking", () => {
  it("sends the password with the sign-in and the one-time key, and makes the file afterwards", async () => {
    answers({ outcome: "ok", id: FILE });
    const res = await post({ action: "ask", password: "secret words" });
    expect(await res.json()).toEqual({ outcome: "ok" });
    expect(sent()).toContain("session-1");
    expect(sent()).toContain(KEY);
    expect(making).not.toHaveBeenCalled();
    await afterWork[0]!();
    expect(making.mock.calls[0]![1]).toBe(FILE);
  });
  it("starts nothing for a wrong password, and asks nothing without one", async () => {
    answers({ outcome: "wrong" });
    expect(await (await post({ action: "ask", password: "no" })).json()).toEqual({
      outcome: "wrong",
    });
    expect(afterWork).toHaveLength(0);
    rpc.mockReset();
    expect((await post({ action: "ask" })).status).toBe(400);
    expect((await post({ action: "remove" })).status).toBe(404);
    expect(rpc).not.toHaveBeenCalled();
  });
});

describe("the emailed code", () => {
  it("goes to the person's own email and never back to the browser", async () => {
    answers({ outcome: "sent", code: "482913", email: "asha@example.com" });
    emailCode.mockResolvedValue(true);
    const text = await (await post({ action: "send_code" })).text();
    expect(JSON.parse(text)).toEqual({ outcome: "sent", email: "asha@example.com" });
    expect(text).not.toContain("482913");
    expect(emailCode.mock.calls[0]!.slice(0, 2)).toEqual(["asha@example.com", "482913"]);
  });
  it("says so when the email did not leave, and stops too many asks", async () => {
    answers({ outcome: "sent", code: "482913", email: "asha@example.com" });
    emailCode.mockResolvedValue(false);
    expect((await (await post({ action: "send_code" })).json()).outcome).toBe("code_not_sent");
    mayAskCode = false;
    expect((await post({ action: "send_code" })).status).toBe(429);
  });
});

describe("opening a zip", () => {
  it("is no attempt to sign in, a password and a code are", async () => {
    maySignIn = false;
    answers({ path: "t/f/2.zip", part: 2, parts: 12, day: "2026-12-26" });
    createSignedUrl.mockResolvedValue({ data: { signedUrl: "https://files.test/x" }, error: null });
    expect((await post({ action: "open", id: FILE, part: 2 })).status).toBe(200);
    rpc.mockReset();
    for (const body of [{ action: "ask", password: "x" }, { action: "send_code" }]) {
      const res = await post(body);
      expect([res.status, await res.json()]).toEqual([429, { error: "address_blocked" }]);
    }
    expect(rpc).not.toHaveBeenCalled();
  });
  it("gives a link of one minute with a name that sorts", async () => {
    answers({ path: "t/f/2.zip", part: 2, parts: 12, day: "2026-12-26" });
    createSignedUrl.mockResolvedValue({ data: { signedUrl: "https://files.test/x" }, error: null });
    const res = await post({ action: "open", id: FILE, part: 2 });
    expect(await res.json()).toEqual({ url: "https://files.test/x" });
    expect(createSignedUrl).toHaveBeenCalledWith("t/f/2.zip", 60, {
      download: "homedesk-asha-sons-kochi-2026-12-26-02-of-12.zip",
    });
  });
  it("passes on why not, and never a link", async () => {
    answers(null, "link_ended");
    const res = await post({ action: "open", id: FILE, part: 1 });
    expect([res.status, await res.json()]).toEqual([400, { error: "link_ended" }]);
    expect((await post({ action: "open", id: "../x", part: 1 })).status).toBe(400);
    expect((await post({ action: "open", id: FILE, part: 1.5 })).status).toBe(400);
    expect(createSignedUrl).not.toHaveBeenCalled();
  });
});
