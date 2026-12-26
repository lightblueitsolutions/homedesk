import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { TerminologyScreen } from "./components/TerminologyScreen";
import { TERM_DEFAULTS, TERM_KEYS, TERM_ROWS, termProblems, type TermWords } from "./terminology";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn(), replace: vi.fn() }),
  usePathname: () => "/settings/terminology",
}));

const words: TermWords = {
  branch_label_singular: "Branch",
  branch_label_plural: "Branches",
  branch_head_label: "Branch head",
  customer_label_singular: "Patient",
  customer_label_plural: "Patients",
  front_desk_label: "Front desk",
};

describe("Terminology words (standard 6.1 §8.7)", () => {
  it("covers every key once, each with a default", () => {
    const used = TERM_ROWS.flatMap((r) => [r.one, ...(r.many ? [r.many] : [])]);
    expect([...used].sort()).toEqual([...TERM_KEYS].sort());
    for (const k of TERM_KEYS) expect(TERM_DEFAULTS[k].length).toBeGreaterThan(1);
    expect(TERM_DEFAULTS.branch_label_singular).toBe("Location");
  });

  it("refuses short words and Brand as a place", () => {
    expect(termProblems(words)).toEqual([]);
    expect(termProblems({ ...words, branch_label_singular: "Brand" })).toEqual([
      "branch_label_singular",
    ]);
    expect(termProblems({ ...words, customer_label_plural: " x " })).toEqual([
      "customer_label_plural",
    ]);
  });
});

describe("Terminology screen", () => {
  it("shows each word with its default, resets one and saves all", async () => {
    const save = vi.fn().mockResolvedValue({ ok: true });
    render(<TerminologyScreen initial={words} canEdit save={save} />);
    expect(screen.getByText("Location / Locations")).toBeTruthy();
    expect((screen.getByLabelText("Customer: One") as HTMLInputElement).value).toBe("Patient");
    fireEvent.click(screen.getAllByRole("button", { name: "Reset" })[0]!);
    expect((screen.getByLabelText("Location: One") as HTMLInputElement).value).toBe("Location");
    expect((screen.getByLabelText("Location: Many") as HTMLInputElement).value).toBe("Locations");
    fireEvent.click(screen.getByRole("button", { name: "Save words" }));
    await waitFor(() => expect(save).toHaveBeenCalledTimes(1));
    expect(save.mock.calls[0]![0]).toMatchObject({
      branch_label_singular: "Location",
      customer_label_singular: "Patient",
    });
    expect(await screen.findByRole("button", { name: "Saved" })).toBeTruthy();
    // The next change says that it is not saved yet.
    fireEvent.change(screen.getByLabelText("Customer: One"), { target: { value: "Member" } });
    expect(screen.getByText(/Not saved yet/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Saved" })).toBeNull();
  });

  it("still says Saved after the new words drew the screen again", () => {
    render(<TerminologyScreen initial={words} canEdit save={vi.fn()} justSaved />);
    expect(screen.getByRole("status").textContent).toMatch(/Saved/);
    fireEvent.change(screen.getByLabelText("Customer: One"), { target: { value: "Member" } });
    expect(screen.queryByRole("status")).toBeNull();
  });

  it("does not send a word it knows is wrong, and shows the database's refusal in words", async () => {
    const save = vi.fn().mockResolvedValue({ ok: false, error: "not_allowed" });
    render(<TerminologyScreen initial={words} canEdit save={save} />);
    fireEvent.change(screen.getByLabelText("Location: One"), { target: { value: "Brand" } });
    fireEvent.click(screen.getByRole("button", { name: "Save words" }));
    expect(screen.getByRole("alert").textContent).toMatch(/Brand is not a place/);
    expect(save).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText("Location: One"), { target: { value: "Store" } });
    fireEvent.click(await screen.findByRole("button", { name: "Save words" }));
    expect((await screen.findByRole("alert")).textContent).toMatch(/Only the Super Admin/);
  });

  it("says so when no answer comes, and can be pressed again (DL-6225)", async () => {
    const save = vi.fn().mockRejectedValueOnce(new TypeError("Failed to fetch"));
    save.mockResolvedValueOnce({ ok: true });
    render(<TerminologyScreen initial={words} canEdit save={save} />);
    fireEvent.change(screen.getByLabelText("Customer: One"), { target: { value: "Member" } });
    fireEvent.click(screen.getByRole("button", { name: "Save words" }));
    expect((await screen.findByRole("alert")).textContent).toMatch(/connection/i);
    fireEvent.click(screen.getByRole("button", { name: "Save words" }));
    expect(await screen.findByRole("button", { name: "Saved" })).toBeTruthy();
    // The same key, so the words cannot be saved twice.
    expect(save.mock.calls[1]![1]).toBe(save.mock.calls[0]![1]);
  });

  it("is read only for everyone but the Super Admin", () => {
    render(<TerminologyScreen initial={words} canEdit={false} save={vi.fn()} />);
    expect((screen.getByLabelText("Location: One") as HTMLInputElement).disabled).toBe(true);
    expect(screen.queryByRole("button", { name: "Save words" })).toBeNull();
  });
});
