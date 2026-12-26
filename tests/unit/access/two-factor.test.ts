import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({
  cookies: async () => ({ get: () => undefined, set: () => undefined }),
}));
const { base32Decode, base32Encode, hotp, newTotpSecret, otpauthUri, verifyTotp } =
  await import("@/core/auth/totp");
const { seal, unseal } = await import("@/core/auth/seal");
const { newBackupCodes, newTrustToken, normaliseBackupCode, sha256, newAuthenticator } =
  await import("@/core/auth/two-factor");

// RFC 6238 appendix B, SHA-1 seed "12345678901234567890".
const SEED = base32Encode(Buffer.from("12345678901234567890"));

describe("authenticator codes (standard 6.1 §5.7, DL-3123)", () => {
  it("match the RFC 6238 test vectors", () => {
    expect(hotp(SEED, Math.floor(59 / 30))).toBe("287082");
    expect(hotp(SEED, Math.floor(1111111109 / 30))).toBe("081804");
    expect(hotp(SEED, Math.floor(1234567890 / 30))).toBe("005924");
    expect(hotp(SEED, Math.floor(2000000000 / 30))).toBe("279037");
  });
  it("round-trip base32 and make 32-character keys", () => {
    expect(base32Decode(SEED).toString()).toBe("12345678901234567890");
    expect(newTotpSecret()).toMatch(/^[A-Z2-7]{32}$/);
  });
  it("accept the step before and after, and refuse a used step", () => {
    const now = 1_700_000_000_000;
    const step = Math.floor(now / 30000);
    expect(verifyTotp(SEED, hotp(SEED, step), now)).toBe(step);
    expect(verifyTotp(SEED, hotp(SEED, step - 1), now)).toBe(step - 1);
    expect(verifyTotp(SEED, hotp(SEED, step + 1), now)).toBe(step + 1);
    expect(verifyTotp(SEED, hotp(SEED, step - 2), now)).toBeNull();
    expect(verifyTotp(SEED, hotp(SEED, step), now, step)).toBeNull();
    expect(verifyTotp(SEED, "12345", now)).toBeNull();
  });
  it("name HomeDesk in the app", () => {
    expect(otpauthUri("ABCD", "arjun")).toBe(
      "otpauth://totp/HomeDesk%3Aarjun?secret=ABCD&issuer=HomeDesk&algorithm=SHA1&digits=6&period=30",
    );
  });
});

describe("the authenticator key is kept encrypted", () => {
  it("opens only with the same server key", () => {
    const sealed = seal("JBSWY3DPEHPK3PXP", "server-key-one");
    expect(sealed).toMatch(/^v1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/);
    expect(sealed).not.toContain("JBSWY3DPEHPK3PXP");
    expect(unseal(sealed, "server-key-one")).toBe("JBSWY3DPEHPK3PXP");
    expect(unseal(sealed, "server-key-two")).toBeNull();
    // One character is changed to another one: a fixed ending is now and then the one already there.
    const [v, iv, body] = sealed.split(".") as [string, string, string];
    const changed = `${v}.${iv}.${body[0] === "A" ? "B" : "A"}${body.slice(1)}`;
    expect(unseal(changed, "server-key-one")).toBeNull();
  });
  it("set-up gives a QR code and a typed key but no key without a server secret", () => {
    const old = { ...process.env };
    delete process.env.TWO_FACTOR_KEY;
    delete process.env.SUPABASE_SECRET_KEY;
    delete process.env.SUPABASE_SERVICE_ROLE_KEY;
    expect(newAuthenticator("arjun")).toBeNull();
    process.env.TWO_FACTOR_KEY = "test-key";
    const s = newAuthenticator("arjun");
    expect(s?.key).toMatch(/^([A-Z2-7]{4} ){7}[A-Z2-7]{4}$/);
    expect(s?.qr.size).toBeGreaterThan(20);
    expect(unseal(s!.sealed, "test-key")?.length).toBe(32);
    process.env = old;
  });
});

describe("backup codes and remembered computers", () => {
  it("make 10 different codes and keep only their hashes", () => {
    const { codes, hashes } = newBackupCodes();
    expect(codes).toHaveLength(10);
    expect(new Set(codes).size).toBe(10);
    for (const c of codes) expect(c).toMatch(/^[a-z2-9]{5}-[a-z2-9]{5}$/);
    expect(hashes[0]).toBe(sha256(normaliseBackupCode(codes[0]!.toUpperCase().replace("-", " "))));
    for (const h of hashes) expect(h).toMatch(/^[0-9a-f]{64}$/);
  });
  it("a remember token is random and stored only as its hash", () => {
    const a = newTrustToken();
    const b = newTrustToken();
    expect(a.token).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(a.token).not.toBe(b.token);
    expect(a.hash).toBe(sha256(a.token));
  });
});
