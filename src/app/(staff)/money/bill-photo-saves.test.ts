import { beforeEach, describe, expect, it, vi } from "vitest";
import { describeSaves, id, KEY, replaceWorld, world } from "../../../../tests/unit/support/saves";

// Adding a photo: the order it is for, and the ticket that lets storage accept the file.
const job = vi.fn();
const ticket = vi.fn();
replaceWorld({
  from: (table: string) => ({
    select: () => ({
      eq: (_c: string, value: string) => ({ maybeSingle: async () => job(table, value) }),
    }),
  }),
  storage: {
    from: (bucket: string) => ({
      createSignedUploadUrl: async (path: string) => ticket(bucket, path),
    }),
  },
});
const b = await import("./bill-photos");

describeSaves(
  "bill photo saves",
  {
    abandonBillPhoto: {
      run: b.abandonBillPhoto,
      door: "money_action",
      action: "remove_bill_photo",
      good: id(1),
      sends: { attachment_id: id(1), reason: "Upload did not finish" },
      refuses: [["x", "value_invalid"]],
    },
    removeBillPhoto: {
      run: b.removeBillPhoto,
      door: "money_action",
      action: "remove_bill_photo",
      good: { attachmentId: id(1), reason: " Wrong bill " },
      sends: { attachment_id: id(1), reason: "Wrong bill" },
      refuses: [
        [null, "value_invalid"],
        [{ attachmentId: "x" }, "value_invalid"],
        [{ reason: "" }, "reason_required"],
        [{ reason: "x".repeat(301) }, "reason_required"],
      ],
    },
    "sendBillPhotoCheck, an amount was read": {
      run: b.sendBillPhotoCheck,
      door: "money_action",
      action: "check_bill_photo",
      good: { attachmentId: id(1), answer: "differs", readAmount: "1,100.00", numberSeen: false },
      sends: {
        attachment_id: id(1),
        answer: "differs",
        read_amount: "1100.00",
        number_seen: false,
      },
      refuses: [
        [{ attachmentId: 1 }, "value_invalid"],
        [{ numberSeen: "no" }, "value_invalid"],
        [{ answer: "paid" }, "value_invalid"],
        // "Matches" and "differs" speak about an amount, so there must be one.
        [{ readAmount: null }, "value_invalid"],
        [{ answer: "matches", readAmount: "0" }, "value_invalid"],
      ],
    },
    "sendBillPhotoCheck, nothing could be read": {
      run: b.sendBillPhotoCheck,
      door: "money_action",
      action: "check_bill_photo",
      good: { attachmentId: id(1), answer: "unread", readAmount: null, numberSeen: false },
      sends: { attachment_id: id(1), answer: "unread", read_amount: null, number_seen: false },
      refuses: [],
    },
    markBillPhotoSeen: {
      run: b.markBillPhotoSeen,
      door: "money_action",
      action: "bill_photo_looked_at",
      good: id(1),
      sends: { attachment_id: id(1) },
      refuses: [[undefined, "value_invalid"]],
    },
  },
  false,
);

describe("prepareBillPhoto", () => {
  const good = { jobId: id(1), size: 200_000, mimeType: "image/jpeg", fileName: " bill.jpg " };
  const prepare = (change: object = {}, key = KEY) =>
    b.prepareBillPhoto({ ...good, ...change }, key);
  const actions = () => world.door.mock.calls.map((c) => c[1].p_action);

  beforeEach(() => {
    job.mockReset().mockResolvedValue({ data: { customer_id: id(2) }, error: null });
    ticket.mockReset().mockResolvedValue({ data: { token: "once" }, error: null });
    world.door.mockResolvedValue({ data: { data: { id: id(3) } }, error: null });
  });

  it("records the photo first, then asks storage for a ticket for that same place", async () => {
    const answer = await prepare();
    const args = world.door.mock.calls[0]![1].p_args as Record<string, unknown>;
    expect(actions()).toEqual(["add_bill_photo"]);
    expect(args).toMatchObject({
      job_id: id(1),
      file_name: "bill.jpg",
      mime_type: "image/jpeg",
      size_bytes: 200_000,
    });
    expect(args.storage_path).toMatch(
      new RegExp(`^t1/customers/${id(2)}/jobs/${id(1)}/[0-9a-f-]{36}\\.jpg$`),
    );
    expect(job).toHaveBeenCalledExactlyOnceWith("jobs", id(1));
    expect(ticket).toHaveBeenCalledExactlyOnceWith("attachments", args.storage_path);
    expect(answer).toEqual({
      ok: true,
      data: { attachmentId: id(3), path: args.storage_path, token: "once" },
    });
  });

  it("gives the same tap sent twice the same place, so it is one photo", async () => {
    await prepare();
    await prepare();
    await prepare({}, id(4));
    const places = ticket.mock.calls.map((c) => c[1]);
    expect(places[0]).toBe(places[1]);
    expect(places[2]).not.toBe(places[0]);
  });

  it("refuses a wrong file or order before anything is recorded", async () => {
    for (const [change, error] of [
      [{ jobId: "x" }, "value_invalid"],
      [{ size: 0 }, "value_invalid"],
      [{ size: 1.5 }, "value_invalid"],
      [{ size: "200" }, "value_invalid"],
      [{ size: 500 * 1024 * 1024 }, "file_too_big"],
      [{ mimeType: "text/html" }, "file_type_invalid"],
      [{ mimeType: "toString" }, "file_type_invalid"],
      [{ mimeType: undefined }, "file_type_invalid"],
    ] as const)
      expect(await prepare(change), JSON.stringify(change)).toEqual({ ok: false, errors: [error] });
    expect(await prepare({}, "twice")).toEqual({ ok: false, errors: ["value_invalid"] });
    // An order the person may not see is not there for them.
    job.mockResolvedValue({ data: null, error: null });
    expect(await prepare()).toEqual({ ok: false, errors: ["not_found"] });
    world.me = null;
    expect(await prepare()).toEqual({ ok: false, errors: ["not_signed_in"] });
    expect(world.door).not.toHaveBeenCalled();
    expect(ticket).not.toHaveBeenCalled();
  });

  it("asks storage for nothing when the database refuses", async () => {
    world.door.mockResolvedValue({ data: null, error: { code: "42501" } });
    expect(await prepare()).toEqual({ ok: false, errors: ["not_allowed"] });
    expect(ticket).not.toHaveBeenCalled();
  });

  it("clears the record away when storage gives no ticket", async () => {
    ticket.mockResolvedValue({ data: null, error: { message: "refused" } });
    expect(await prepare()).toEqual({ ok: false, errors: ["failed"] });
    expect(actions()).toEqual(["add_bill_photo", "remove_bill_photo"]);
    expect(world.door.mock.calls[1]![1].p_args).toMatchObject({ attachment_id: id(3) });
  });
});
