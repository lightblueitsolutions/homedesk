import { describe, expect, it, vi } from "vitest";
import { answered, isUnanswered, keyed, keyedAnswer, takeKey } from "./keyed";
import { t } from "@/core/i18n";

type Answer = { ok: true; data: string } | { ok: false; errors: string[] };
const dropped = () => Promise.reject(new TypeError("Failed to fetch"));

describe("a save without an answer (DL-6225)", () => {
  it("says no_connection instead of breaking the page, and a retry sends the same key", async () => {
    const save = vi.fn<(id: string, key: string) => Promise<Answer>>().mockImplementation(dropped);
    const first = await keyedAnswer(save, "Test.save")("a");
    expect(first).toMatchObject({
      ok: false,
      error: "no_connection",
      errorKey: "no_connection",
      errors: ["no_connection"],
    });
    expect(isUnanswered(first)).toBe(true);

    save.mockResolvedValue({ ok: true, data: "saved" });
    expect(await keyedAnswer(save, "Test.save")("a")).toEqual({ ok: true, data: "saved" });
    expect(save.mock.calls[1]![1]).toBe(save.mock.calls[0]![1]);

    // Answered: the next press is a new save with a key of its own.
    await keyedAnswer(save, "Test.save")("a");
    expect(save.mock.calls[2]![1]).not.toBe(save.mock.calls[0]![1]);
  });

  it("keeps the key when the server itself does not know what happened", async () => {
    const save = vi.fn<(id: string, key: string) => Promise<Answer>>();
    save.mockResolvedValueOnce({ ok: false, errors: ["failed"] });
    save.mockResolvedValueOnce({ ok: false, errors: ["amount_invalid"] });
    save.mockResolvedValueOnce({ ok: true, data: "saved" });
    for (let i = 0; i < 3; i++) await keyedAnswer(save, "Test.save")("a");
    const keys = save.mock.calls.map((c) => c[1]);
    expect(keys[1]).toBe(keys[0]);
    expect(keys[2], "a refusal for a reason is an answer").not.toBe(keys[0]);
  });

  it("passes a refusal on as it is, and it is not a lost connection", async () => {
    const refused: Answer = { ok: false, errors: ["not_allowed"] };
    const answer = await answered(async () => refused);
    expect(answer).toBe(refused);
    expect(isUnanswered(answer)).toBe(false);
    expect(isUnanswered({ ok: true })).toBe(false);
  });

  it("lets Next.js move to another page", async () => {
    const move = Object.assign(new Error("NEXT_REDIRECT"), {
      digest: "NEXT_REDIRECT;replace;/;307;",
    });
    await expect(answered(() => Promise.reject(move))).rejects.toBe(move);
  });

  it("leaves keyed as it was for screens that handle the failure themselves", async () => {
    await expect(
      keyed(dropped as (key: string) => Promise<Answer>, "Test.dropped")(),
    ).rejects.toThrow("Failed to fetch");
  });

  it("has words in every module, whichever way the screen looks them up", () => {
    const words = t("core.errors.noConnection");
    expect(words).toMatch(/Nothing is saved twice/);
    for (const key of [
      "money.errors",
      "jobs.errors",
      "access.admin.errors",
      "recurring.dialog.errors",
      "nowhere",
    ])
      expect(t(`${key}.no_connection`)).toBe(words);
  });

  const ORDER = "11111111-1111-4111-8111-111111111111";
  const OTHER = "22222222-2222-4222-8222-222222222222";
  type Note = (order: string, text: string, key: string) => Promise<Answer>;
  const saved: Answer = { ok: true, data: "saved" };

  it("keeps the key when the page was read again and gave the screen a new function", async () => {
    const lost = vi.fn<Note>().mockImplementation(dropped);
    await keyedAnswer(lost, "Notes.add")(ORDER, "Ring twice");
    const again = vi.fn<Note>().mockResolvedValue(saved);
    await keyedAnswer(again, "Notes.add")(ORDER, "Ring twice");
    expect(again.mock.calls[0]![2]).toBe(lost.mock.calls[0]![2]);
  });

  it("gives another save of the page a key of its own, also for the same values", async () => {
    const approve = vi.fn<(id: string, key: string) => Promise<Answer>>(dropped);
    const settle = vi.fn<(id: string, key: string) => Promise<Answer>>(dropped);
    await keyedAnswer(approve, "Payouts.approve")(ORDER);
    await keyedAnswer(settle, "Payouts.settle")(ORDER);
    expect(settle.mock.calls[0]![1]).not.toBe(approve.mock.calls[0]![1]);
  });

  it("takes the first value chosen again as a new wish, once another one was saved", async () => {
    const save = vi.fn<(at: string, key: string) => Promise<Answer>>();
    save.mockRejectedValueOnce(new TypeError("Failed to fetch")).mockResolvedValue(saved);
    for (const at of ["08:00", "09:00", "08:00"]) await keyedAnswer(save, "Briefing.save")(at);
    expect(save.mock.calls[2]![1]).not.toBe(save.mock.calls[0]![1]);
  });

  it("but keeps the key of another record, and of a save that is still on its way", async () => {
    let arrive: (a: Answer) => void = () => {};
    const save = vi.fn<Note>();
    save
      .mockRejectedValueOnce(new TypeError("Failed to fetch"))
      .mockReturnValueOnce(new Promise((done) => (arrive = done)))
      .mockResolvedValue(saved);
    const add = keyedAnswer(save, "Notes.other");
    await add(ORDER, "Lost");
    const slow = add(OTHER, "Slow");
    await add(OTHER, "Quick");
    void add(OTHER, "Slow");
    arrive(saved);
    await slow;
    await add(ORDER, "Lost");
    const keyOf = (n: number) => save.mock.calls[n]![2];
    expect(keyOf(3), "the slow one, pressed again").toBe(keyOf(1));
    expect(keyOf(4), "the lost one of the other order").toBe(keyOf(0));
  });

  it("does the same for a save sent with fetch", () => {
    const key = (values: unknown, ...reply: { status: number; error?: string }[]) => {
      const one = takeKey("test", values);
      reply.forEach((r) => one.answered(r));
      return one.key;
    };
    const first = key("a");
    // The network dropped, a gateway answered, or the server could not name the fault.
    expect(key("a", { status: 0 }, { status: 502 }, { status: 400, error: "invalid" })).toBe(first);
    expect(key("a", { status: 400, error: "duplicate" })).toBe(first);
    const second = key("a");
    expect(second, "refused for a reason").not.toBe(first);
    key("b", { status: 200 });
    expect(key("a"), "another value was saved since").not.toBe(second);
  });
});
