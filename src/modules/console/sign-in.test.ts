import { NextRequest } from "next/server";
import { beforeEach, describe, expect, it, vi } from "vitest";

// The sign-in pages with the database door replaced: what is asked of it, and how often.
const auth = vi.hoisted(() => vi.fn());
vi.mock("server-only", () => ({}));
vi.mock("next/server", async (real) => ({ ...(await real<object>()), after: vi.fn() }));
vi.mock("./server/emails", () => ({ sendSignInCode: vi.fn(), sendWaitingEmails: vi.fn() }));
vi.mock("./server/door", async (real) => ({ ...(await real<object>()), auth }));

import { hash } from "./server/door";
import { network } from "./server/http";
import { SIGN_IN_PAGES } from "./server/sign-in";

const post = (path: string, ip: string, values: Record<string, string>, cookie = "") => {
  const body = new FormData();
  for (const [k, v] of Object.entries(values)) body.append(k, v);
  return SIGN_IN_PAGES[path]!.post(
    new NextRequest(`https://console.test/${path}`, {
      method: "POST",
      body,
      headers: { "x-forwarded-for": ip, ...(cookie ? { cookie } : {}) },
    }),
  );
};
const asked = (action: string) => auth.mock.calls.filter((c) => c[1] === action);

beforeEach(() => {
  auth.mockReset().mockResolvedValue({ outcome: "no" });
  vi.stubEnv("TWO_FACTOR_KEY", "a-made-up-key-for-this-test-only-0123456789");
});

describe("the brake in front of the database", () => {
  it("counts a whole IPv6 network as one visitor, and every try it stops", async () => {
    const typed = { email: "x@y.test", product_id: "x", password: "x" };
    for (let n = 1; n <= 40; n++) await post("sign-in", `2001:db8:7:1:${n}::1`, typed);
    expect(asked("sign_in")).toHaveLength(30);
    expect(asked("refused")).toHaveLength(10);
    expect(asked("refused")[0]![2]).toEqual({ step: "first" });
    await post("sign-in", "2001:db8:7:2::1", typed);
    expect(asked("sign_in")).toHaveLength(31);
  });

  it("names a network the way the database does", () => {
    expect(network("10.4.0.6")).toBe("10.4.0.6");
    expect(network("::ffff:10.4.0.6")).toBe("10.4.0.6");
    expect(network("2001:db8::1")).toBe(network("2001:0DB8:0:0:ffff::9"));
    expect(network("2001:db8:1:2:3:4:5:6")).toBe(network("2001:db8:1:2::"));
    expect(network("2001:db8:1:2::1")).not.toBe(network("2001:db8:1:3::1"));
    expect(network("::1")).not.toBe(network("1::"));
    expect(network(null)).toBeNull();
  });

  it("also stands before Start on a set-up link", async () => {
    for (let n = 1; n <= 40; n++)
      await post("set-up", "10.4.1.1", { token: "dead" }).catch(() => 0);
    expect(asked("setup_start")).toHaveLength(30);
  });
});

describe("Start on a set-up link", () => {
  const go = async (outcome: string, cookie = "") => {
    auth.mockResolvedValue({ outcome });
    return (await post("set-up", "10.4.1.2", { token: "link" }, cookie)).headers;
  };

  it("goes on with a fresh link, with a token of this browser's own", async () => {
    const headers = await go("ok");
    expect(headers.get("location")).toBe("/set-up/details");
    expect(headers.get("set-cookie")).toMatch(/^__Host-console_setup=/);
  });

  it("goes on where it was only when the database says it is the same link", async () => {
    const headers = await go("started", "__Host-console_setup=mine");
    expect([headers.get("location"), headers.get("set-cookie")]).toEqual(["/set-up/details", null]);
    expect(asked("setup_start")[0]![2].held_hash).toBe(hash("mine"));
  });

  it("shows a dead link as dead, also in a browser halfway through another set-up", async () => {
    expect((await go("no", "__Host-console_setup=mine")).get("location")).toBe("/set-up/used");
    const page = await SIGN_IN_PAGES["set-up/used"]!.get(
      new NextRequest("https://console.test/set-up/used"),
    );
    expect([page.status, await page.text()]).toEqual([
      410,
      expect.stringContaining("This link does not work."),
    ]);
  });
});
