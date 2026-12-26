import { beforeEach, describe, expect, it, vi } from "vitest";

type Rpc = (fn: string, a: Record<string, unknown>) => Promise<{ data: unknown; error: unknown }>;
const rpc = vi.fn<Rpc>();
const upload = vi.fn(async (): Promise<{ error: unknown }> => ({ error: null }));
const remove = vi.fn(async () => ({ error: null }));
const cookie = { value: "s".repeat(43) as string | undefined };

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ cookies: async () => ({ get: () => cookie }) }));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc, storage: { from: () => ({ upload, remove }) } }),
}));
vi.mock("@/modules/sms/server/deliver", () => ({ deliverAndStrip: vi.fn() }));
vi.mock("@/modules/sms/server/gateway", () => ({ isSmsConfigured: () => true }));
vi.mock("@/modules/booking/server/jpeg", () => ({
  cleanJpeg: (b: Uint8Array) => (b[0] === 1 ? b.slice(0, 3) : null),
}));

const { POST } = await import("./route");

const CODE = "c".repeat(43);
const KEY = "a1b00000-0000-4000-8000-000000000001";
const send = (
  body: Uint8Array,
  over: { origin?: string; type?: string; key?: string; code?: string; length?: string } = {},
) =>
  POST(
    new Request(`https://site.test/api/b/x/photo?request=${over.key ?? KEY}`, {
      method: "POST",
      headers: {
        origin: over.origin ?? "https://site.test",
        host: "site.test",
        "Content-Type": over.type ?? "image/jpeg",
        ...(over.length ? { "Content-Length": over.length } : {}),
      },
      body: body as BodyInit,
    }),
    { params: Promise.resolve({ code: over.code ?? CODE }) },
  );
const state = async (r: Response) => [r.status, ((await r.json()) as { state?: string }).state];
const photo = Uint8Array.from([1, 2, 3, 4]);

beforeEach(() => {
  rpc
    .mockReset()
    .mockImplementation(async (fn) =>
      fn === "booking_photo_start"
        ? { data: { state: "ok", id: "p1", path: "t/customers/c/jobs/j/p1.jpg" }, error: null }
        : { data: { state: "ok" }, error: null },
    );
  upload.mockClear().mockResolvedValue({ error: null });
  remove.mockClear();
  cookie.value = "s".repeat(43);
});

describe("adding a photo on the public booking page (DL-6420)", () => {
  it("stores the cleaned picture under the name the database gave, then writes it down", async () => {
    expect(await state(await send(photo))).toEqual([200, "ok"]);
    expect(rpc.mock.calls[0]).toEqual([
      "booking_photo_start",
      expect.objectContaining({ p_token: cookie.value, p_request_key: KEY }),
    ]);
    const [path, bytes, how] = upload.mock.calls[0] as unknown as [string, Uint8Array, object];
    expect(path).toBe("t/customers/c/jobs/j/p1.jpg");
    expect([...bytes]).toEqual([1, 2, 3]);
    expect(how).toMatchObject({ contentType: "image/jpeg", upsert: false });
    expect(rpc.mock.calls[1]).toEqual([
      "booking_photo_saved",
      { p_token: cookie.value, p_photo_id: "p1", p_size_bytes: 3 },
    ]);
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(remove).not.toHaveBeenCalled();
  });

  it("asks nothing of the database for a call that is wrong in itself", async () => {
    expect(await state(await send(photo, { type: "text/html" }))).toEqual([415, "not_a_photo"]);
    expect(await state(await send(photo, { key: "1" }))).toEqual([400, "invalid"]);
    expect(await state(await send(photo, { code: "short" }))).toEqual([404, "not_found"]);
    expect((await send(photo, { origin: "https://other.test" })).status).toBe(403);
    expect(rpc).not.toHaveBeenCalled();
  });

  const droppedOnly = () => {
    expect(rpc.mock.calls.map((c) => c[0])).toEqual([
      "booking_photo_start",
      "booking_photo_dropped",
    ]);
    expect(rpc.mock.calls[1]![1]).toEqual({ p_token: cookie.value, p_photo_id: "p1" });
    expect(upload).not.toHaveBeenCalled();
    rpc.mockClear();
  };

  it("gives the place back when what comes is not a picture", async () => {
    expect(await state(await send(Uint8Array.from([9, 9])))).toEqual([415, "not_a_photo"]);
    droppedOnly();
  });

  it("stops reading a photo that is too big, whatever its header says", async () => {
    const big = new Uint8Array(4 * 1024 * 1024 + 1).fill(1);
    expect(await state(await send(big))).toEqual([413, "too_big"]);
    droppedOnly();
    expect(await state(await send(photo, { length: "99999999" }))).toEqual([413, "too_big"]);
    droppedOnly();
  });

  it("does not read a photo before the database says yes, nor wait for ever (DL-6424)", async () => {
    const never = () => new ReadableStream<Uint8Array>({ start() {} });
    const post = (body: BodyInit) =>
      POST(
        new Request(`https://site.test/api/b/x/photo?request=${KEY}`, {
          method: "POST",
          headers: { origin: "https://site.test", host: "site.test", "Content-Type": "image/jpeg" },
          body,
          duplex: "half",
        } as RequestInit),
        { params: Promise.resolve({ code: CODE }) },
      );
    rpc.mockResolvedValueOnce({ data: { state: "expired" }, error: null });
    expect(await state(await post(never()))).toEqual([409, "expired"]);
    rpc.mockClear();
    vi.useFakeTimers();
    try {
      const slow = post(never());
      await vi.advanceTimersByTimeAsync(46_000);
      expect(await state(await slow)).toEqual([503, "failed"]);
    } finally {
      vi.useRealTimers();
    }
    droppedOnly();
  });

  it("stores nothing without a session or when the database says no", async () => {
    rpc.mockResolvedValue({ data: { state: "limit" }, error: null });
    expect(await state(await send(photo))).toEqual([409, "limit"]);
    cookie.value = undefined;
    expect(await state(await send(photo))).toEqual([409, "expired"]);
    expect(upload).not.toHaveBeenCalled();
  });

  it("leaves no file behind when the request was refused in between", async () => {
    rpc.mockImplementation(async (fn) =>
      fn === "booking_photo_start"
        ? { data: { state: "ok", id: "p1", path: "p" }, error: null }
        : { data: { state: fn === "booking_photo_saved" ? "invalid" : "dropped" }, error: null },
    );
    expect(await state(await send(photo))).toEqual([409, "invalid"]);
    expect(remove).toHaveBeenCalledWith(["p"]);
    expect(rpc).toHaveBeenLastCalledWith("booking_photo_dropped", expect.anything());
  });

  it("keeps a photo that is on the order when only the answer got lost (DL-6424)", async () => {
    rpc.mockImplementation(async (fn) =>
      fn === "booking_photo_start"
        ? { data: { state: "ok", id: "p1", path: "p" }, error: null }
        : fn === "booking_photo_saved"
          ? { data: null, error: { message: "fetch failed" } }
          : { data: { state: "kept" }, error: null },
    );
    expect(await state(await send(photo))).toEqual([200, "ok"]);
    expect(remove).not.toHaveBeenCalled();
    // Nobody knows: the file stays until the clean-up of the database decides.
    rpc.mockImplementation(async (fn) =>
      fn === "booking_photo_start"
        ? { data: { state: "ok", id: "p1", path: "p" }, error: null }
        : { data: null, error: { message: "fetch failed" } },
    );
    expect(await state(await send(photo))).toEqual([503, "failed"]);
    expect(remove).not.toHaveBeenCalled();
  });

  it("says so when the store fails", async () => {
    upload.mockResolvedValue({ error: { message: "down" } });
    expect(await state(await send(photo))).toEqual([503, "failed"]);
    expect(rpc).toHaveBeenLastCalledWith("booking_photo_dropped", expect.anything());
  });
});
