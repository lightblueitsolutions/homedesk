import { describe, expect, it, vi } from "vitest";
import { NextRequest } from "next/server";

vi.mock("server-only", () => ({}));
import { typedIn } from "./server/http";

const send = (values: Record<string, string>) => {
  const body = new FormData();
  for (const [k, v] of Object.entries(values)) body.append(k, v);
  return typedIn(new NextRequest("https://x.test/", { method: "POST", body }));
};

// Text the database cannot keep must reach it as a wrong value, never as a fault nobody counts.
describe("what was typed", () => {
  it("loses the invisible zero character", async () => {
    expect(await send({ email: "a\u0000b@c.test", password: "\u0000x" })).toEqual({
      email: "ab@c.test",
      password: "x",
    });
  });

  it("is cut between two characters, never inside one", async () => {
    const { note } = await send({ note: `${"a".repeat(1999)}\u{1F600}` });
    expect(note).toBe("a".repeat(1999));
  });
});
