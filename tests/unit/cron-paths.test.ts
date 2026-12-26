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
