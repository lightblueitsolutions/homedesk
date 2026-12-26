// @vitest-environment jsdom
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { answered } from "@/core/idempotency/keyed";
import { HeldFields, useHeld } from "./held-fields";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ refresh }) }));
vi.mock("@/core/ui/ended-sign-in", () => ({ wentToSignIn: async () => false }));

function Form({ save }: { save: () => Promise<{ ok: boolean }> }) {
  const [held, heard] = useHeld();
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        void answered(save).then(heard);
      }}
    >
      <HeldFields held={held}>
        <input aria-label="Amount" />
      </HeldFields>
      <button type="submit">{"Save"}</button>
    </form>
  );
}
const press = () => act(async () => fireEvent.click(screen.getByRole("button")));
const isHeld = () => screen.getByLabelText("Amount").matches(":disabled");

describe("a form that keeps one key", () => {
  const reach = (...answers: ("yes" | "no")[]) => {
    const f = vi.fn(async () => {
      if ((answers.length > 1 ? answers.shift() : answers[0]) === "no") throw new Error("offline");
      return new Response("{}");
    });
    vi.stubGlobal("fetch", f);
    return f;
  };
  afterEach(() => {
    vi.unstubAllGlobals();
    refresh.mockClear();
  });
  const lost = () => Promise.reject(new Error("network"));

  it("holds its fields until it is saved, and is not freed by a refusal that says nothing sure", async () => {
    reach("yes");
    const save = vi.fn<() => Promise<{ ok: boolean }>>();
    save.mockImplementationOnce(lost).mockResolvedValueOnce({ ok: false });
    save.mockResolvedValueOnce({ ok: true });
    render(<Form save={save} />);
    expect(isHeld()).toBe(false);
    await press();
    expect(isHeld()).toBe(true);
    await press();
    expect(isHeld()).toBe(true);
    await press();
    expect(isHeld()).toBe(false);
  });

  it("is not held by a clear refusal, and is by one that does not know what happened", async () => {
    const save = vi.fn<() => Promise<{ ok: boolean; errors?: string[] }>>();
    save.mockResolvedValueOnce({ ok: false, errors: ["amount_invalid"] });
    save.mockResolvedValueOnce({ ok: false, errors: ["failed"] });
    render(<Form save={save} />);
    await press();
    expect(isHeld()).toBe(false);
    await press();
    expect(isHeld()).toBe(true);
    save.mockResolvedValueOnce({ ok: true });
    await press();
  });

  it("reads the page again when it is closed unanswered, but only once the server is there", async () => {
    const asked = reach("no", "yes");
    const { unmount } = render(<Form save={lost} />);
    await press();
    unmount();
    await waitFor(() => expect(asked).toHaveBeenCalledTimes(1));
    expect(refresh, "without a connection the router would leave the page").not.toHaveBeenCalled();
    window.dispatchEvent(new Event("online"));
    await waitFor(() => expect(refresh).toHaveBeenCalledTimes(1));
  });

  it("does so too when it was closed while the save was still on its way", async () => {
    reach("yes");
    let lose: (e: Error) => void = () => undefined;
    const { unmount } = render(<Form save={() => new Promise((_r, no) => (lose = no))} />);
    await press();
    unmount();
    expect(refresh).not.toHaveBeenCalled();
    lose(new Error("network"));
    await waitFor(() => expect(refresh).toHaveBeenCalledTimes(1));
  });

  it("leaves the page alone when every press was answered", async () => {
    const asked = reach("yes");
    const { unmount } = render(<Form save={async () => ({ ok: true })} />);
    await press();
    unmount();
    expect(asked).not.toHaveBeenCalled();
    expect(refresh).not.toHaveBeenCalled();
  });

  // One key for the life of a form means: its values may not change under an unanswered save.
  it("is how every such form of the product works", () => {
    /** These show what was really saved as their very next screen. */
    const SHOWS_IT = [
      "src/modules/booking/components/BookingPage.tsx",
      "src/modules/jobs/components/FirstEntryForm.tsx",
      "src/modules/money/components/DayCloseScreen.tsx",
      "src/modules/platform/ui/OnboardScreen.tsx",
      // No fields: a link that notes that it was pressed.
      "src/modules/loyalty/ui/RemindLink.tsx",
    ];
    const files = execFileSync("git", ["ls-files", "src/**/*.tsx"], { encoding: "utf8" })
      .split("\n")
      .filter((f) => f && !/\.test\./.test(f) && !SHOWS_IT.includes(f));
    const open: string[] = [];
    let forms = 0;
    for (const f of files)
      for (const part of readFileSync(f, "utf8").split(/\n(?=(?:export )?function )/)) {
        if (!/useState\((newKey|newRequestKey|\(\) => crypto\.randomUUID\(\))\)/.test(part))
          continue;
        forms++;
        if (!part.includes("<HeldFields")) open.push(`${f}: ${part.slice(0, 60)}`);
      }
    expect(forms).toBeGreaterThan(10);
    expect(open).toEqual([]);
  });
});
