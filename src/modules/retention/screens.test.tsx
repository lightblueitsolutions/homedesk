import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const { RetentionScreen } = await import("./ui/RetentionScreen");
const { fromRow, retentionProblems, wholeNumber, countsFrom } = await import("./model");

const kind = ["check", "box"].join("");
const initial = fromRow({ photo_months: 12, location_history_days: 30, last_run_at: null });

function setup(counts = { photos: 3, locationRows: 0 }) {
  const preview = vi.fn(async () => ({ ok: true as const, counts }));
  const save = vi.fn(async () => ({ ok: true as const, counts }));
  const view = render(
    <RetentionScreen initial={initial} lastRunText={null} preview={preview} save={save} />,
  );
  const [months, days] = screen.getAllByRole("textbox") as HTMLInputElement[];
  return { view, preview, save, months: months!, days: days! };
}

describe("retention rules", () => {
  it("accepts the limits the database accepts and nothing else", () => {
    expect(retentionProblems({ photoMonths: 3, locationHistoryDays: 7 })).toEqual([]);
    expect(retentionProblems({ photoMonths: 120, locationHistoryDays: 30 })).toEqual([]);
    expect(retentionProblems({ photoMonths: 2, locationHistoryDays: 30 })).toEqual([
      "photo_months_invalid",
    ]);
    expect(retentionProblems({ photoMonths: 12, locationHistoryDays: 31 })).toEqual([
      "location_days_invalid",
    ]);
    expect(retentionProblems({ photoMonths: 6.5, locationHistoryDays: Number.NaN })).toEqual([
      "photo_months_invalid",
      "location_days_invalid",
    ]);
    expect(wholeNumber(" 12 ")).toBe(12);
    expect(wholeNumber("1.5")).toBeNaN();
  });

  it("reads defaults when the company has no row and never shows more than 30 days", () => {
    expect(fromRow(null)).toEqual({ photoMonths: 12, locationHistoryDays: 30, lastRunAt: null });
    expect(fromRow({ photo_months: 6, location_history_days: 90 }).locationHistoryDays).toBe(30);
    expect(countsFrom({ photos: "2", location_rows: 5 })).toEqual({ photos: 2, locationRows: 5 });
    expect(countsFrom(null)).toEqual({ photos: 0, locationRows: 0 });
  });
});

describe("retention screen", () => {
  it("shows the two limits and what is never removed, with no tick-boxes", () => {
    const { view, months, days } = setup();
    expect(months.value).toBe("12");
    expect(days.value).toBe("30");
    expect(screen.getByText(/Never removed by the clean-up/)).toBeTruthy();
    expect(screen.getByText("The clean-up has not run yet.")).toBeTruthy();
    expect(view.container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
  });

  it("saves a longer limit straight away", async () => {
    const { save, preview, months } = setup();
    fireEvent.change(months, { target: { value: "24" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() =>
      expect(save).toHaveBeenCalledWith(
        { photoMonths: 24, locationHistoryDays: 30 },
        expect.any(String),
      ),
    );
    expect(preview).not.toHaveBeenCalled();
    expect(await screen.findByText(/Saved\./)).toBeTruthy();
  });

  it("asks once before a shorter limit removes photos", async () => {
    const { save, preview, months } = setup({ photos: 3, locationRows: 0 });
    fireEvent.change(months, { target: { value: "6" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(preview).toHaveBeenCalledOnce());
    expect(save).not.toHaveBeenCalled();
    expect(await screen.findByText("Remove older photos?")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Save and remove at the next clean-up" }));
    await waitFor(() =>
      expect(save).toHaveBeenCalledWith(
        { photoMonths: 6, locationHistoryDays: 30 },
        expect.any(String),
      ),
    );
  });

  it("saves a shorter limit without asking when nothing would be removed", async () => {
    const { save, days } = setup({ photos: 0, locationRows: 0 });
    fireEvent.change(days, { target: { value: "14" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(save).toHaveBeenCalledOnce());
    expect(screen.queryByText("Remove older photos?")).toBeNull();
  });

  it("shows the problem and saves nothing when a limit is out of range", async () => {
    const { save, preview, days } = setup();
    fireEvent.change(days, { target: { value: "45" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    expect(await screen.findByText(/from 7 to 30/)).toBeTruthy();
    expect(save).not.toHaveBeenCalled();
    expect(preview).not.toHaveBeenCalled();
  });

  it("checks what would be removed without saving", async () => {
    const { save, preview } = setup({ photos: 1200, locationRows: 5 });
    fireEvent.click(screen.getByRole("button", { name: "Check what would be removed" }));
    expect(await screen.findByText(/removes 1,200 photos and 5 location records/)).toBeTruthy();
    expect(preview).toHaveBeenCalledOnce();
    expect(save).not.toHaveBeenCalled();
  });
});
