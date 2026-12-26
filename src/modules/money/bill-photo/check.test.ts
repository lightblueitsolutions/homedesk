import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { BILL_PHOTO_LIMIT_MS, checkBillPhoto, type BillReader } from "./check";

const photo = new File(["x"], "bill.jpg", { type: "image/jpeg" });
const reader =
  (total: number | null, seen = false): BillReader =>
  async () => ({ total, numberSeen: seen });

describe("the bill photo check", () => {
  beforeEach(() => void vi.useFakeTimers());
  afterEach(() => void vi.useRealTimers());

  it("says matches only when the photo's total is the typed amount to the paisa", async () => {
    expect(await checkBillPhoto(photo, { amount: 900, number: "A1" }, reader(90000, true))).toEqual(
      {
        answer: "matches",
        amount: 900,
        numberSeen: true,
      },
    );
    expect((await checkBillPhoto(photo, { amount: 900.5, number: "" }, reader(90050))).answer).toBe(
      "matches",
    );
  });

  it("says differs, with what it read, when the photo's total is another amount", async () => {
    expect(await checkBillPhoto(photo, { amount: 900, number: "" }, reader(95000))).toMatchObject({
      answer: "differs",
      amount: 950,
    });
  });

  it("never lets the bill number change the answer", async () => {
    for (const seen of [true, false]) {
      expect(
        (await checkBillPhoto(photo, { amount: 900, number: "A1" }, reader(90000, seen))).answer,
      ).toBe("matches");
      expect(
        (await checkBillPhoto(photo, { amount: 900, number: "A1" }, reader(null, seen))).answer,
      ).toBe("unread");
    }
  });

  it("says could not read when the total is not sure, the reader fails, or the file is a PDF", async () => {
    const never = vi.fn(reader(90000));
    const pdf = new File(["x"], "bill.pdf", { type: "application/pdf" });
    expect((await checkBillPhoto(photo, { amount: 900, number: "" }, reader(null))).answer).toBe(
      "unread",
    );
    expect(
      (
        await checkBillPhoto(photo, { amount: 900, number: "" }, () =>
          Promise.reject(new Error("no")),
        )
      ).answer,
    ).toBe("unread");
    expect((await checkBillPhoto(pdf, { amount: 900, number: "" }, never)).answer).toBe("unread");
    expect(never).not.toHaveBeenCalled();
  });

  it("gives up after its time limit and tells the reader to stop", async () => {
    let stopped: AbortSignal | undefined;
    const slow: BillReader = (_file, _number, signal) => {
      stopped = signal;
      return new Promise(() => {});
    };
    const answer = checkBillPhoto(photo, { amount: 900, number: "" }, slow);
    await vi.advanceTimersByTimeAsync(BILL_PHOTO_LIMIT_MS - 1);
    expect(stopped?.aborted).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    expect((await answer).answer).toBe("unread");
    expect(stopped?.aborted).toBe(true);
    expect(BILL_PHOTO_LIMIT_MS).toBe(12_000);
  });
});
