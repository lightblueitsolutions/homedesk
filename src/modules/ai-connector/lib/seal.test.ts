// @vitest-environment node
import { describe, expect, it } from "vitest";
import { isToken, newToken, seal, tokenExpiry, unseal } from "./seal";

describe("AI connector token sealing (DL-1003)", () => {
  it("makes 43-character web-safe tokens, all different", () => {
    const a = newToken();
    expect(isToken(a)).toBe(true);
    expect(new Set(Array.from({ length: 50 }, newToken)).size).toBe(50);
  });

  it("opens a sealed value only with the same token and purpose", () => {
    const token = newToken();
    const sealed = seal(token, "access", { t: "secret-session" });
    expect(sealed).not.toContain("secret-session");
    expect(unseal(token, "access", sealed)).toEqual({ t: "secret-session" });
    expect(unseal(newToken(), "access", sealed)).toBeNull();
    expect(unseal(token, "refresh", sealed)).toBeNull();
  });

  it("refuses a changed sealed value", () => {
    const token = newToken();
    const sealed = seal(token, "access", { t: "x" });
    const flipped = sealed.slice(0, -2) + (sealed.endsWith("A") ? "BB" : "AA");
    expect(unseal(token, "access", flipped)).toBeNull();
    expect(unseal(token, "access", "short")).toBeNull();
  });

  it("reads the expiry of a sign-in token", () => {
    const payload = Buffer.from(JSON.stringify({ exp: 1_900_000_000 })).toString("base64url");
    expect(tokenExpiry(`h.${payload}.s`)).toBe(1_900_000_000);
    expect(tokenExpiry("nonsense")).toBeNull();
  });
});
