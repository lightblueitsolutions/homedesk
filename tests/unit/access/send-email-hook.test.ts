import { createHmac } from "node:crypto";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
const { verifyHookCall, emailsFor, isUndeliverable, handleSendEmailHook } =
  await import("@/core/auth/send-email-hook");

// A made-up secret in Supabase's format, for these tests only.
const KEY = Buffer.from("homedesk-test-hook-secret-0123456789").toString("base64");
const SECRET = `v1,whsec_${KEY}`;
const KEYS = [
  "SEND_EMAIL_HOOK_SECRET",
  "EMAIL_PROVIDER",
  "ZOHO_CPAAS_API_KEY",
  "EMAIL_FROM",
  "NEXT_PUBLIC_SUPABASE_URL",
  "NEXT_PUBLIC_SITE_URL",
];

function signed(body: string, opts: { ts?: number; secretB64?: string; id?: string } = {}) {
  const id = opts.id ?? "msg_test_1";
  const ts = String(opts.ts ?? Math.floor(Date.now() / 1000));
  const sig = createHmac("sha256", Buffer.from(opts.secretB64 ?? KEY, "base64"))
    .update(`${id}.${ts}.${body}`)
    .digest("base64");
  return new Headers({
    "webhook-id": id,
    "webhook-timestamp": ts,
    "webhook-signature": `v1,${sig}`,
  });
}

function payload(type: string, user: Record<string, string>, extra: Record<string, string> = {}) {
  return {
    user: { id: "u1", ...user },
    email_data: {
      token: "305805",
      token_hash: "hash_main_0123456789",
      redirect_to: "",
      email_action_type: type,
      site_url: "",
      token_new: "",
      token_hash_new: "",
      ...extra,
    },
  };
}

describe("Supabase send-email hook (standard 6.1 §11.6, DL-3850)", () => {
  const saved: Record<string, string | undefined> = {};
  beforeEach(() => {
    for (const k of KEYS) {
      saved[k] = process.env[k];
      delete process.env[k];
    }
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://example.supabase.co";
    process.env.NEXT_PUBLIC_SITE_URL = "https://homedesk.example";
  });
  afterEach(() => {
    for (const k of KEYS) {
      if (saved[k] === undefined) delete process.env[k];
      else process.env[k] = saved[k];
    }
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  describe("signature check", () => {
    const body = JSON.stringify(payload("recovery", { email: "a@example.com" }));

    it("accepts a correctly signed, fresh call", () => {
      const v = verifyHookCall(body, signed(body), SECRET);
      expect(v.ok).toBe(true);
    });

    it("refuses a call signed with another secret", () => {
      const other = Buffer.from("someone-else-secret-0123456789abcd").toString("base64");
      expect(verifyHookCall(body, signed(body, { secretB64: other }), SECRET)).toEqual({
        ok: false,
        status: 401,
      });
    });

    it("refuses a changed body", () => {
      const h = signed(body);
      expect(verifyHookCall(body.replace("a@example.com", "b@example.com"), h, SECRET).ok).toBe(
        false,
      );
    });

    it("refuses a call older or newer than 5 minutes", () => {
      const now = Math.floor(Date.now() / 1000);
      expect(verifyHookCall(body, signed(body, { ts: now - 301 }), SECRET, now).ok).toBe(false);
      expect(verifyHookCall(body, signed(body, { ts: now + 301 }), SECRET, now).ok).toBe(false);
      expect(verifyHookCall(body, signed(body, { ts: now - 299 }), SECRET, now).ok).toBe(true);
    });

    it("refuses missing headers", () => {
      expect(verifyHookCall(body, new Headers(), SECRET)).toEqual({ ok: false, status: 401 });
    });

    it("answers 'not configured' while no secret is set", () => {
      expect(verifyHookCall(body, signed(body), undefined)).toEqual({ ok: false, status: 503 });
      expect(verifyHookCall(body, signed(body), "v1,whsec_!!")).toEqual({ ok: false, status: 503 });
    });

    it("accepts the right signature among several", () => {
      const h = signed(body);
      h.set("webhook-signature", `v1,AAAA ${h.get("webhook-signature")}`);
      expect(verifyHookCall(body, h, SECRET).ok).toBe(true);
    });
  });

  describe("which emails a call asks for", () => {
    it("a password reset goes to the person with a code and a Supabase link", () => {
      const [e, ...rest] = emailsFor(payload("recovery", { email: "a@example.com" }));
      expect(rest).toEqual([]);
      expect(e!.to).toBe("a@example.com");
      expect(e!.subject).toContain("Reset");
      expect(e!.text).toContain("305805");
      expect(e!.text).toContain(
        "https://example.supabase.co/auth/v1/verify?token=hash_main_0123456789&type=recovery",
      );
      expect(e!.text).toContain("redirect_to=https%3A%2F%2Fhomedesk.example");
    });

    it("confirm email, magic link and invite each make one email", () => {
      for (const type of ["signup", "magiclink", "invite"])
        expect(emailsFor(payload(type, { email: "a@example.com" }))).toHaveLength(1);
    });

    it("a secure email change sends to both addresses with the right code each", () => {
      const out = emailsFor(
        payload(
          "email_change",
          { email: "old@example.com", new_email: "new@example.com" },
          { token: "111111", token_new: "222222", token_hash_new: "hash_for_current_000" },
        ),
      );
      expect(out.map((e) => e.to)).toEqual(["old@example.com", "new@example.com"]);
      expect(out[0]!.text).toContain("111111");
      expect(out[0]!.text).toContain("token=hash_for_current_000");
      expect(out[1]!.text).toContain("222222");
      expect(out[1]!.text).toContain("token=hash_main_0123456789");
    });

    it("a secure email change without a new address never sends both codes to one inbox", () => {
      const out = emailsFor(
        payload(
          "email_change",
          { email: "old@example.com" },
          { token: "111111", token_new: "222222", token_hash_new: "hash_for_current_000" },
        ),
      );
      expect(out).toHaveLength(1);
      expect(out[0]!.text).not.toContain("222222");
    });

    it("a plain email change sends one email to the new address", () => {
      const out = emailsFor(
        payload("email_change", { email: "old@example.com", new_email: "new@example.com" }),
      );
      expect(out).toHaveLength(1);
      expect(out[0]!.to).toBe("new@example.com");
      expect(out[0]!.text).toContain("305805");
    });

    it("notices get a short notice, unknown types send nothing", () => {
      const [n] = emailsFor(payload("password_changed_notification", { email: "a@example.com" }));
      expect(n!.subject).toContain("change");
      expect(emailsFor(payload("something_new", { email: "a@example.com" }))).toEqual([]);
      expect(emailsFor(null)).toEqual([]);
    });

    it("tells the old address when an account's email was changed", () => {
      const p = payload(
        "email_changed_notification",
        { email: "new@example.com" },
        { old_email: "old@example.com" },
      );
      expect(emailsFor(p).map((e) => e.to)).toEqual(["old@example.com"]);
    });

    it("HomeDesk's hidden sign-in addresses can never receive mail", () => {
      expect(isUndeliverable("s.0123abcd@login.homedesk.invalid")).toBe(true);
      expect(isUndeliverable("not-an-address")).toBe(true);
      expect(isUndeliverable("a@example.com")).toBe(false);
    });
  });

  describe("the whole call", () => {
    beforeEach(() => {
      process.env.SEND_EMAIL_HOOK_SECRET = SECRET;
      process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
      process.env.EMAIL_FROM = "HomeDesk <no-reply@example.invalid>";
    });

    it("sends through the one sender (Zoho CPaaS) and answers 200", async () => {
      const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 200 }));
      vi.stubGlobal("fetch", fetchMock);
      const body = JSON.stringify(payload("recovery", { email: "a@example.com" }));
      const out = await handleSendEmailHook(body, signed(body));
      expect(out).toEqual({ status: 200, body: {} });
      expect(fetchMock).toHaveBeenCalledTimes(1);
      expect(fetchMock.mock.calls[0]![0]).toBe("https://cpaas.zoho.in/v1.1/email");
      expect(JSON.parse(fetchMock.mock.calls[0]![1].body).to).toEqual([
        { email_address: { address: "a@example.com" } },
      ]);
      expect(JSON.parse(fetchMock.mock.calls[0]![1].body).client_reference).toBe(
        "supabase-hook:msg_test_1:0",
      );
    });

    it("sends both emails of a secure email change together", async () => {
      const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 200 }));
      vi.stubGlobal("fetch", fetchMock);
      const body = JSON.stringify(
        payload(
          "email_change",
          { email: "old@example.com", new_email: "new@example.com" },
          { token: "111111", token_new: "222222", token_hash_new: "hash_for_current_000" },
        ),
      );
      expect(await handleSendEmailHook(body, signed(body))).toEqual({ status: 200, body: {} });
      const keys = fetchMock.mock.calls.map((c) => JSON.parse(c[1].body).client_reference);
      expect(keys).toEqual(["supabase-hook:msg_test_1:0", "supabase-hook:msg_test_1:1"]);
    });

    it("answers 'not configured' while the Supabase address is missing", async () => {
      delete process.env.NEXT_PUBLIC_SUPABASE_URL;
      const body = JSON.stringify(payload("recovery", { email: "a@example.com" }));
      expect((await handleSendEmailHook(body, signed(body))).status).toBe(503);
    });

    it("drops mail for a hidden sign-in address without calling Zoho", async () => {
      const fetchMock = vi.fn();
      vi.stubGlobal("fetch", fetchMock);
      const body = JSON.stringify(payload("magiclink", { email: "s.00ff@login.homedesk.invalid" }));
      expect(await handleSendEmailHook(body, signed(body))).toEqual({ status: 200, body: {} });
      expect(fetchMock).not.toHaveBeenCalled();
    });

    it("refuses an unsigned call without sending anything", async () => {
      const fetchMock = vi.fn();
      vi.stubGlobal("fetch", fetchMock);
      const body = JSON.stringify(payload("recovery", { email: "a@example.com" }));
      const out = await handleSendEmailHook(body, new Headers());
      expect(out.status).toBe(401);
      expect(fetchMock).not.toHaveBeenCalled();
    });

    it("on a failed send: one retry, then the plain message, nothing personal logged", async () => {
      const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
      const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 500 }));
      vi.stubGlobal("fetch", fetchMock);
      const body = JSON.stringify(payload("recovery", { email: "a@example.com" }));
      const out = await handleSendEmailHook(body, signed(body));
      expect(out).toEqual({
        status: 500,
        body: { error: { http_code: 500, message: "We couldn't send the email, try again." } },
      });
      expect(fetchMock).toHaveBeenCalledTimes(2);
      const logged = log.mock.calls.map((c) => String(c[0])).join("\n");
      expect(logged).not.toContain("a@example.com");
      expect(logged).not.toContain("305805");
      expect(logged).toContain("supabase_auth");
    });

    it("answers 'not configured' while the secret is missing", async () => {
      delete process.env.SEND_EMAIL_HOOK_SECRET;
      const body = JSON.stringify(payload("recovery", { email: "a@example.com" }));
      expect((await handleSendEmailHook(body, signed(body))).status).toBe(503);
    });
  });
});
