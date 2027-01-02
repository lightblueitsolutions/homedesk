import { afterEach, describe, expect, it, vi } from "vitest";
import { act, render, screen } from "@testing-library/react";
import { openStored } from "./no-connection";
import { Toaster, toast } from "./toast";

vi.mock("./ended-sign-in", () => ({ wentToSignIn: async () => false }));

describe("opening a stored photo (DL-6236)", () => {
  afterEach(() => {
    act(() => toast.clear());
    vi.restoreAllMocks();
  });
  const tab = () => ({ opener: window as unknown, location: { href: "" }, close: vi.fn() });

  it("opens the tab in the press itself and sends the link there", async () => {
    const t = tab();
    const open = vi.spyOn(window, "open").mockReturnValue(t as unknown as Window);
    let give!: (url: string) => void;
    const done = openStored(() => new Promise<string>((r) => (give = r)));
    expect(open).toHaveBeenCalledTimes(1);
    give("https://x.test/photo");
    await done;
    expect(t.location.href).toBe("https://x.test/photo");
    expect(t.opener).toBeNull();
    expect(t.close).not.toHaveBeenCalled();
  });

  it.each([
    ["no link could be made", async () => null, /could not be opened/],
    ["no answer came", () => Promise.reject(new Error("off")), /No answer came back/],
  ])("says so and closes the empty tab when %s", async (_name, link, text) => {
    const t = tab();
    vi.spyOn(window, "open").mockReturnValue(t as unknown as Window);
    render(<Toaster />);
    await act(async () => openStored(link));
    expect(await screen.findByText(text)).toBeTruthy();
    expect(t.close).toHaveBeenCalled();
  });
});
