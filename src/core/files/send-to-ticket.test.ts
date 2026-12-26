// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { sendToTicket } from "./send-to-ticket";

const file = new File(["abc"], "bill.jpg", { type: "image/jpeg" });
const ticket = { path: "tenant/job/one.jpg", token: "a+b/c=" };

describe("sending a file with its one-time ticket (DL-5935)", () => {
  const sent = vi.fn();
  beforeEach(() => {
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://files.example.com");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "public-key");
    vi.stubGlobal("fetch", sent);
    sent.mockReset().mockResolvedValue({ ok: true });
  });
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.unstubAllGlobals();
  });

  it("puts the file at the ticket's own place, never over another one", async () => {
    expect(await sendToTicket("attachments", ticket, file)).toBe(true);
    const [url, init] = sent.mock.calls[0]! as [string, RequestInit & { body: FormData }];
    const u = new URL(url);
    expect(u.origin + u.pathname).toBe(
      "https://files.example.com/storage/v1/object/upload/sign/attachments/tenant/job/one.jpg",
    );
    expect(u.searchParams.get("token")).toBe("a+b/c=");
    expect(init.method).toBe("PUT");
    expect(init.headers).toEqual({
      apikey: "public-key",
      authorization: "Bearer public-key",
      "x-upsert": "false",
    });
    expect([...init.body.keys()]).toEqual(["cacheControl", ""]);
    expect((init.body.get("") as File).type).toBe("image/jpeg");
  });
  it("says so when storage refuses it, when the line drops, and when nothing is set up", async () => {
    sent.mockResolvedValue({ ok: false });
    expect(await sendToTicket("attachments", ticket, file)).toBe(false);
    sent.mockRejectedValue(new TypeError("offline"));
    expect(await sendToTicket("attachments", ticket, file)).toBe(false);
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "");
    sent.mockClear();
    expect(await sendToTicket("attachments", ticket, file)).toBe(false);
    expect(sent).not.toHaveBeenCalled();
  });
  it("keeps a name with a question mark or a hash inside the path", async () => {
    await sendToTicket("attachments", { path: "tenant/a?b#c.jpg", token: "t" }, file);
    const u = new URL(sent.mock.calls[0]![0] as string);
    expect(decodeURIComponent(u.pathname)).toMatch(/\/attachments\/tenant\/a\?b#c\.jpg$/);
    expect([...u.searchParams.keys()]).toEqual(["token"]);
  });
});
