import { act, render } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { CompanyWordsProvider, WORDS_POLL_MS } from "@/core/i18n/CompanyWordsProvider";
import { displayMark, screenDisplay } from "./mark";

// An open screen follows the company's display switches (DL-5249): the Owner hides phone numbers,
// and a colleague's screen that was already open hides them too, without a reload.

const refresh = vi.hoisted(() => vi.fn());
const router = vi.hoisted(() => ({ current: null as unknown }));
router.current = { refresh };
vi.mock("next/navigation", () => ({ useRouter: () => router.current }));

const words = { branch: "Branch", branches: "Branches", head: "Branch head" };
const shown = displayMark({ showDate: true, hidePhones: false });
const hidden = displayMark({ showDate: true, hidePhones: true });
const answer = (body: unknown) =>
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => ({ ok: true, json: async () => body })),
  );
const halfMinute = () => act(async () => void (await vi.advanceTimersByTimeAsync(WORDS_POLL_MS)));

describe("the display switches as read from the company", () => {
  it("hides numbers when the settings could not be read, and only then guesses", () => {
    expect(screenDisplay(null)).toEqual({ showDate: false, hidePhones: true });
    expect(screenDisplay({ clock_show_date: true, mask_phones: false })).toEqual({
      showDate: true,
      hidePhones: false,
    });
    expect(screenDisplay({ clock_show_date: false, mask_phones: true })).toEqual({
      showDate: false,
      hidePhones: true,
    });
  });
});

describe("an open screen", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    refresh.mockReset();
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });
  const open = (display = shown) =>
    render(
      <CompanyWordsProvider words={words} display={display}>
        <input aria-label="Search" />
      </CompanyWordsProvider>,
    );

  it("reads the page again within half a minute once numbers are hidden", async () => {
    answer({ words, display: hidden });
    open();
    expect(refresh).not.toHaveBeenCalled();
    await halfMinute();
    expect(refresh).toHaveBeenCalledTimes(1);
  });

  it("stays as it is while nothing changed, or when the switches could not be read", async () => {
    answer({ words, display: shown });
    open();
    await halfMinute();
    answer({ words });
    await halfMinute();
    expect(refresh).not.toHaveBeenCalled();
  });

  it("follows although a field was left focused, such as the search box or a picker", async () => {
    answer({ words, display: hidden });
    const { getByLabelText } = open();
    act(() => getByLabelText("Search").focus());
    await halfMinute();
    expect(refresh).toHaveBeenCalledTimes(1);
  });

  it("new company words wait until the person has left the field: they draw every text again", async () => {
    answer({ words: { ...words, branch: "Clinic" }, display: shown });
    const { getByLabelText } = open();
    act(() => getByLabelText("Search").focus());
    await halfMinute();
    expect(refresh).not.toHaveBeenCalled();
    act(() => getByLabelText("Search").blur());
    await halfMinute();
    expect(refresh).toHaveBeenCalledTimes(1);
  });
});
