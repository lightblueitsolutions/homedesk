import { afterEach, describe, expect, it, vi } from "vitest";
import { t } from "@/core/i18n";
import { errorKey, postJson } from "./post";

const answer = (body: string, status: number) =>
  vi.stubGlobal("fetch", () => Promise.resolve(new Response(body, { status })));

afterEach(() => vi.unstubAllGlobals());

describe("too many tries (TC-P22M4-21, DL-5261)", () => {
  it.each([
    ["a page", "<html>Too many requests</html>"],
    ["its own JSON", '{"error":{"code":"429","message":"Too Many Requests"}}'],
    ["nothing", ""],
    ["an empty JSON answer", "null"],
  ])("the firewall's refusal as %s reads as wait a minute", async (_, body) => {
    answer(body, 429);
    const res = await postJson("/api/auth/sign-in", {});
    expect(res.ok).toBe(false);
    expect(errorKey(res.data)).toBe("wait_a_minute");
  });

  it("the route's own reason is kept", async () => {
    answer('{"error":"address_blocked"}', 429);
    expect(errorKey((await postJson("/api/auth/sign-in", {})).data)).toBe("address_blocked");
  });

  it("every screen that asks for a password or code has the words", () => {
    for (const screen of ["signIn", "code", "newPassword", "link", "profile", "handover"])
      expect(t(`access.${screen}.errors.wait_a_minute`)).toBe("Too many tries. Wait a minute.");
  });
});
