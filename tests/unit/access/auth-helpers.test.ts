import { describe, expect, it } from "vitest";
import {
  isCode,
  isValidUsername,
  normaliseUsername,
  passwordProblem,
} from "@/core/auth/password-policy";
import { deviceLabel, isSameOrigin, visitorIp, visitorPlace } from "@/core/auth/request";
import { sessionIdOf } from "@/core/auth/jwt";
import { safeNext } from "@/modules/access/ui/next-path";

const h = (o: Record<string, string>) => ({ get: (k: string) => o[k.toLowerCase()] ?? null });

describe("password policy (assumption 01-13)", () => {
  it("needs 8+ characters with a letter and a number", () => {
    expect(passwordProblem("abc123")).toBe("too_short");
    expect(passwordProblem("abcdefgh")).toBe("needs_number");
    expect(passwordProblem("12345678")).toBe("needs_letter");
    expect(passwordProblem("test-pass-42")).toBeNull();
  });
  it("refuses more than 72 bytes (the hashing limit)", () => {
    expect(passwordProblem("a1".repeat(36))).toBeNull();
    expect(passwordProblem("a1".repeat(36) + "x")).toBe("too_long");
    expect(passwordProblem("é1".repeat(25))).toBe("too_long"); // 75 bytes
  });
});

describe("usernames and codes", () => {
  it("are typed in any case and stored lowercase", () => {
    expect(normaliseUsername("  DEMO ")).toBe("demo");
    expect(isValidUsername("demo")).toBe(true);
    // Standard 5.1 (DL-2860): 3-30 of a-z 0-9 . _ -, starting and ending with a letter or number.
    expect(isValidUsername("abc")).toBe(true);
    expect(isValidUsername("ab")).toBe(false);
    expect(isValidUsername("asha_nair")).toBe(true);
    expect(isValidUsername(".asha")).toBe(false);
    expect(isValidUsername("asha-")).toBe(false);
    expect(isValidUsername("a".repeat(30))).toBe(true);
    expect(isValidUsername("a".repeat(31))).toBe(false);
    expect(isValidUsername("has space")).toBe(false);
  });
  it("codes are exactly 6 digits", () => {
    expect(isCode("123456")).toBe(true);
    expect(isCode("12345")).toBe(false);
    expect(isCode("12345a")).toBe(false);
  });
});

describe("visitor address (review of PR 5, B3)", () => {
  it("never trusts a visitor-sent cf-connecting-ip, on Vercel or elsewhere", () => {
    const spoof = { "cf-connecting-ip": "1.2.3.4", "x-forwarded-for": "9.9.9.9" };
    expect(visitorIp(h(spoof), false)).toBe("9.9.9.9");
    expect(visitorIp(h({ ...spoof, "x-vercel-forwarded-for": "8.8.8.8" }), true)).toBe("8.8.8.8");
    expect(visitorIp(h({ "cf-connecting-ip": "1.2.3.4" }), true)).toBeNull();
  });
  it("on Vercel uses the platform's own headers first", () => {
    expect(
      visitorIp(
        h({
          "x-vercel-forwarded-for": "8.8.8.8",
          "x-real-ip": "7.7.7.7",
          "x-forwarded-for": "6.6.6.6",
        }),
        true,
      ),
    ).toBe("8.8.8.8");
    expect(visitorIp(h({ "x-real-ip": "7.7.7.7", "x-forwarded-for": "6.6.6.6" }), true)).toBe(
      "7.7.7.7",
    );
    expect(visitorIp(h({ "x-forwarded-for": "6.6.6.6" }), true)).toBe("6.6.6.6");
  });
  it("elsewhere takes the last forwarded entry, never a typed first entry", () => {
    expect(visitorIp(h({ "x-forwarded-for": "6.6.6.6, 5.5.5.5" }), false)).toBe("5.5.5.5");
  });
  it("ignores values that are not addresses", () => {
    expect(visitorIp(h({ "x-forwarded-for": "not-an-ip" }), false)).toBeNull();
    expect(visitorIp(h({ "x-vercel-forwarded-for": "not-an-ip" }), true)).toBeNull();
    expect(visitorIp(h({}), false)).toBeNull();
  });
  it("labels devices without storing the full browser string", () => {
    expect(
      deviceLabel(
        h({ "user-agent": "Mozilla/5.0 (Linux; Android 14) Chrome/130.0 Mobile Safari/537.36" }),
      ),
    ).toBe("Chrome on Android");
  });
});

describe("same-site check", () => {
  const req = (headers: Record<string, string>) =>
    new Request("https://app.example/api/x", { method: "POST", headers });
  it("accepts this site and refuses others or a missing origin", () => {
    expect(isSameOrigin(req({ origin: "https://app.example", host: "app.example" }))).toBe(true);
    expect(isSameOrigin(req({ origin: "https://evil.example", host: "app.example" }))).toBe(false);
    expect(isSameOrigin(req({ host: "app.example" }))).toBe(false);
  });
});

describe("session id from a fresh token", () => {
  const token = (payload: object) =>
    `x.${Buffer.from(JSON.stringify(payload)).toString("base64url")}.y`;
  it("reads session_id and nothing else", () => {
    expect(sessionIdOf(token({ session_id: "abc" }))).toBe("abc");
    expect(sessionIdOf(token({ sub: "abc" }))).toBeNull();
    expect(sessionIdOf("garbage")).toBeNull();
  });
});

describe("where to go after sign-in", () => {
  it("always sends a waiting session to the code step", () => {
    expect(safeNext("/sign-in/code", "/customers")).toBe("/sign-in/code");
  });
  it("returns to the asked-for page on this site only", () => {
    expect(safeNext("/", "/customers/42")).toBe("/customers/42");
    expect(safeNext("/", "//evil.example")).toBe("/");
    expect(safeNext("/", "/\\evil.example")).toBe("/");
    expect(safeNext("/", "https://evil.example")).toBe("/");
    expect(safeNext("/", "/api/auth/sign-out")).toBe("/");
    expect(safeNext("/", "/sign-in")).toBe("/");
    expect(safeNext("/field", undefined)).toBe("/field");
  });
});

describe("approximate place (standard 5.5)", () => {
  const h = (m: Record<string, string>) => ({ get: (n: string) => m[n] ?? null });
  it("reads Vercel's own geolocation headers, decoded and joined", () => {
    expect(
      visitorPlace(
        h({
          "x-vercel-ip-city": "Thiruvananthapuram",
          "x-vercel-ip-country-region": "KL",
          "x-vercel-ip-country": "IN",
        }),
        true,
      ),
    ).toBe("Thiruvananthapuram, KL, IN");
    expect(visitorPlace(h({ "x-vercel-ip-city": "S%C3%A3o%20Paulo" }), true)).toBe("São Paulo");
  });
  it("keeps only plain text and is empty off Vercel", () => {
    expect(visitorPlace(h({ "x-vercel-ip-city": "<script>Kochi" }), true)).toBe("scriptKochi");
    expect(visitorPlace(h({ "x-vercel-ip-city": "Kochi" }), false)).toBeNull();
    expect(visitorPlace(h({}), true)).toBeNull();
  });
});
