// @vitest-environment jsdom
import { renderHook } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { useOnce } from "./use-once";

vi.mock("@/core/ui/ended-sign-in", () => ({ wentToSignIn: async () => false }));

type Sent = { amount: string; requestKey: string };
const setup = (answers: ("lost" | "saved" | "refused" | "failed")[]) => {
  const sent: Sent[] = [];
  const save = async (i: Sent) => {
    sent.push(i);
    const a = answers[sent.length - 1];
    if (a === "lost") throw new Error("network");
    return a === "saved"
      ? { ok: true as const }
      : { ok: false as const, errors: [a === "failed" ? "failed" : "amount_invalid"] };
  };
  const once = renderHook(() => useOnce()).result.current;
  return { sent, press: (amount: string) => once(save, { amount }) };
};

describe("a save that carries its key in its values", () => {
  it("keeps the key while no answer came back, so the same press saves once", async () => {
    const { sent, press } = setup(["lost", "saved", "saved"]);
    expect(await press("10")).toMatchObject({ ok: false, error: "no_connection" });
    expect(await press("10")).toEqual({ ok: true });
    expect(sent[1]!.requestKey).toBe(sent[0]!.requestKey);
    await press("10");
    expect(sent[2]!.requestKey).not.toBe(sent[0]!.requestKey);
  });

  it("gives changed values their own key, so they never get the old answer", async () => {
    const { sent, press } = setup(["lost", "refused", "saved"]);
    await press("10");
    await press("20");
    expect(sent[1]!.requestKey).not.toBe(sent[0]!.requestKey);
    // Back to the first values: still the first press, which was never answered.
    await press("10");
    expect(sent[2]!.requestKey).toBe(sent[0]!.requestKey);
  });

  it("forgets an unanswered try once something else was saved", async () => {
    const { sent, press } = setup(["lost", "saved", "saved"]);
    await press("on");
    await press("off");
    // "On" again is a new wish: the old answer would leave it off and say it worked.
    await press("on");
    expect(sent[2]!.requestKey).not.toBe(sent[0]!.requestKey);
  });

  it("starts anew after a refusal", async () => {
    const { sent, press } = setup(["refused", "saved"]);
    await press("10");
    await press("10");
    expect(sent[1]!.requestKey).not.toBe(sent[0]!.requestKey);
  });

  it("keeps the key when the server does not know what happened", async () => {
    const { sent, press } = setup(["failed", "saved"]);
    await press("10");
    await press("10");
    expect(sent[1]!.requestKey).toBe(sent[0]!.requestKey);
  });
});
