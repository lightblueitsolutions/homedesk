import { NextRequest } from "next/server";
import { describe, expect, it } from "vitest";
import vercel from "../../vercel.json";
import { proxy } from "@/proxy";

// The scheduler has no sign-in. A scheduled path that the sign-in gate does not let through never
// runs, and nothing says so (DL-5235).
describe("scheduled paths", () => {
  it.each(vercel.crons.map((c) => c.path))("%s reaches its route", async (path) => {
    const res = await proxy(
      new NextRequest(`https://www.homedesk.in${path}`, {
        headers: { authorization: "Bearer test" },
      }),
    );
    expect(res.headers.get("x-middleware-next")).toBe("1");
  });
});

// The customer on the booking page is not signed in either (DL-1441, DL-6420).
describe("the booking page's calls", () => {
  const code = "c".repeat(43);
  it.each(["send", "verify", "info", "slots", "submit", "photo"])(
    "%s reaches its route",
    async (call) => {
      const res = await proxy(
        new NextRequest(`https://www.homedesk.in/api/b/${code}/${call}`, { method: "POST" }),
      );
      expect(res.headers.get("x-middleware-next")).toBe("1");
    },
  );

  it("nothing else under the link is open", async () => {
    const res = await proxy(
      new NextRequest(`https://www.homedesk.in/api/b/${code}/photo/x`, { method: "POST" }),
    );
    expect(res.headers.get("x-middleware-next")).toBeNull();
  });
});
