import { afterEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { toast } from "@/core/ui/toast";
import { JobHistory } from "./components/JobHistory";
import { JobNotesPanel } from "./components/JobNotesPanel";
import { historyText, showExtraCharge, type HistoryEntry, type JobExtras } from "./extras";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
afterEach(() => act(() => toast.clear()));

const formats = {
  day: (d: unknown) => `day ${String(d)}`,
  money: (n: unknown, c?: string) => `${c} ${Number(n).toFixed(2)}`,
};
const base = { at: "2026-12-26T05:00:00Z", by: "Anu", is_system: false };
const line = (e: Omit<Exclude<HistoryEntry, { kind: "stage" }>, "at" | "by" | "is_system">) =>
  historyText({ ...base, ...e } as Exclude<HistoryEntry, { kind: "stage" }>, formats, "INR");

describe("the history of an order in plain words", () => {
  it("says the old and the new value of an edit", () => {
    expect(
      line({
        kind: "change",
        what: "needs_text",
        type: "text",
        old: "Two boxes",
        new: "Three boxes",
        is_hidden: false,
      } as never),
    ).toBe("What is needed changed from “Two boxes” to “Three boxes”");
    expect(
      line({
        kind: "change",
        what: "requested_on",
        type: "date",
        old: "2026-12-26",
        new: "2026-12-27",
        is_hidden: false,
      } as never),
    ).toBe("Day asked for changed from “day 2026-12-26” to “day 2026-12-27”");
  });
  it("names the company's own details, and says a cleared one with its reason", () => {
    const own = { kind: "change", what: "custom", label: "Door colour", is_hidden: false };
    expect(line({ ...own, type: "text", old: null, new: "Blue" } as never)).toBe(
      "Door colour: “Blue”",
    );
    expect(
      line({ ...own, type: "text", old: "Blue", new: null, reason: "Typed twice" } as never),
    ).toBe("Door colour cleared. It was “Blue” · Typed twice");
    expect(line({ ...own, type: "toggle", old: "false", new: "true" } as never)).toBe(
      "Door colour changed from “no” to “yes”",
    );
    expect(line({ ...own, type: "photo", old: null, new: "an-id" } as never)).toBe(
      "Door colour: photo added",
    );
  });
  it("never pretends to know words that were not kept", () => {
    expect(
      line({
        kind: "change",
        what: "proof_note",
        type: "text",
        old: null,
        new: null,
        is_hidden: true,
      } as never),
    ).toBe("Proof note changed");
  });
  it("says files, team, messages and money", () => {
    expect(
      line({ kind: "file", what: "removed", purpose: "job_photo", reason: "Wrong order" } as never),
    ).toBe("Job photo removed · Wrong order");
    expect(line({ kind: "staff", what: "added", name: "Ravi", role: "assigned" } as never)).toBe(
      "Ravi put on the order",
    );
    expect(line({ kind: "staff", what: "added", name: null, role: "assigned" } as never)).toBe(
      "a colleague put on the order",
    );
    expect(
      line({
        kind: "message",
        what: "template",
        name: "Job received",
        channel: "whatsapp",
      } as never),
    ).toBe("Message opened: Job received");
    expect(
      line({ kind: "bill", what: "payment_final", name: "Cash", amount: "250.00" } as never),
    ).toBe("Payment taken: INR 250.00, Cash");
  });
  it("has words for every kind the database can send", () => {
    for (const what of [
      ...["invoice", "correction", "no_invoice", "number", "fee_on", "fee_off"],
      ...["advance", "final", "refund", "correction_plus", "correction_minus", "tip"].map(
        (k) => `payment_${k}`,
      ),
      ...["payment_pay_later_settlement", "payment_membership_sale"],
      ...["pay_advance", "pay_on_delivery", "short"],
    ])
      expect(line({ kind: "bill", what, amount: "1", name: "x" } as never)).not.toContain("jobs.");
    for (const purpose of [
      ...["job_photo", "verification_photo", "proof_of_delivery", "customer_photo"],
      ...["order_upload", "checklist_photo", "invoice_photo"],
    ])
      for (const what of ["added", "removed", "restored"])
        expect(line({ kind: "file", what, purpose } as never)).not.toContain("jobs.");
    for (const what of ["template", "rating_link", "google_review", "tracking_link"])
      expect(line({ kind: "message", what, name: null } as never)).not.toContain("jobs.");
  });
  it("tells HomeDesk's own work from a colleague whose name is not shown", () => {
    const h = { kind: "note" as const, what: "added" as const, at: base.at, by: null };
    render(
      <JobHistory
        entries={[
          { ...h, is_system: true },
          { ...h, is_system: false },
        ]}
        stageName={() => ""}
        currency="INR"
      />,
    );
    const [first, second] = screen.getAllByRole("listitem");
    expect(within(first!).getByText("System")).toBeTruthy();
    expect(within(second!).getByText("A colleague")).toBeTruthy();
  });
});

describe("the extra charge line", () => {
  const extras = (paying: boolean): JobExtras => ({
    flags: [],
    notes: [],
    removable_files: [],
    history: null,
    is_customer_paying_delivery: paying,
    may_decide_cancellation: false,
    is_own_cancel_request: false,
  });
  it("shows for an outside driver only while the customer pays no delivery fee", () => {
    expect(showExtraCharge(true, extras(false))).toBe(true);
    expect(showExtraCharge(true, extras(true))).toBe(false);
    expect(showExtraCharge(false, extras(false))).toBe(false);
  });
});

describe("staff notes", () => {
  const ok = { ok: true as const, data: null };
  const note = { id: "n1", body: "Gate code 4", at: base.at, by: "Anu", can_remove: true };
  it("adds what was typed and clears the box", async () => {
    const add = vi.fn(async () => ok);
    render(<JobNotesPanel jobId="j1" notes={[]} actions={{ add, remove: vi.fn() }} />);
    const button = screen.getByRole("button", { name: "Add note" });
    expect((button as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("New note"), { target: { value: "  Dog in yard " } });
    await act(async () => fireEvent.click(button));
    expect(add).toHaveBeenCalledWith({ jobId: "j1", body: "Dog in yard" }, expect.any(String));
    expect((screen.getByLabelText("New note") as HTMLTextAreaElement).value).toBe("");
  });
  it("keeps a second note that is typed while the first is saved", async () => {
    let done: (v: typeof ok) => void = () => {};
    const add = vi.fn(() => new Promise<typeof ok>((resolve) => (done = resolve)));
    render(<JobNotesPanel jobId="j1" notes={[]} actions={{ add, remove: vi.fn() }} />);
    const box = screen.getByLabelText("New note") as HTMLTextAreaElement;
    fireEvent.change(box, { target: { value: "Dog" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Add note" })));
    fireEvent.change(box, { target: { value: "Second note" } });
    await act(async () => done(ok));
    expect(box.value).toBe("Second note");
  });
  it("keeps what was typed when the save is refused", async () => {
    const add = vi.fn(async () => ({ ok: false as const, errors: ["failed" as const] }));
    render(<JobNotesPanel jobId="j1" notes={[]} actions={{ add, remove: vi.fn() }} />);
    fireEvent.change(screen.getByLabelText("New note"), { target: { value: "Dog" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Add note" })));
    expect((screen.getByLabelText("New note") as HTMLTextAreaElement).value).toBe("Dog");
    expect(screen.getByText("Something went wrong. Try again.")).toBeTruthy();
  });
  it("offers Remove only where the database says so, and asks why", async () => {
    const remove = vi.fn(async () => ok);
    render(
      <JobNotesPanel
        jobId="j1"
        notes={[note, { ...note, id: "n2", body: "Other", can_remove: false }]}
        actions={{ add: vi.fn(), remove }}
      />,
    );
    expect(screen.getAllByRole("button", { name: "Remove" })).toHaveLength(1);
    fireEvent.click(screen.getByRole("button", { name: "Remove" }));
    const box = screen.getByRole("dialog");
    const go = within(box).getByRole("button", { name: "Remove" });
    expect((go as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(within(box).getByRole("textbox"), { target: { value: "Wrong order" } });
    await act(async () => fireEvent.click(go));
    expect(remove).toHaveBeenCalledWith(
      { noteId: "n1", reason: "Wrong order" },
      expect.any(String),
    );
  });
});
