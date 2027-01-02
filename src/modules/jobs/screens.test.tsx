import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { WorkspaceHome } from "./components/WorkspaceHome";
import { Toaster, toast } from "@/core/ui/toast";
import { JobSettingsScreen } from "./components/JobSettingsScreen";
import { AutoClosePanel } from "./components/AutoClosePanel";
import { FALLBACK_REGIONAL } from "@/core/regional/bound";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { BillPhotoCheckPanel } from "./components/BillPhotoCheckPanel";
import { DayCloseAlertPanel } from "./components/DayCloseAlertPanel";
import { OrdersFound } from "./components/OrdersFound";
import { DuplicateWarning } from "./components/DuplicateWarning";
import { QuickEntryDialog } from "./components/QuickEntryDialog";
import type { Board, BoardJob } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const job = (n: number, over: Partial<BoardJob>): BoardJob => ({
  id: id(n),
  job_number: `PD-00000${n}`,
  branch_id: id(90),
  stage_id: id(50),
  is_pending_lead: false,
  is_number_pending: false,
  is_deferred: false,
  call_back_on: null,
  trip_id: null,
  cancel_requested: false,
  needs_text: `Needs ${n}`,
  requested_on: "2026-11-22",
  requested_window: null,
  order_source: "phone",
  entered_at: "2026-11-22T10:00:00Z",
  stage_changed_at: "2026-11-22T10:30:00Z",
  customer_name: `Customer ${n}`,
  holder_name: null,
  customer_mobile: "9847012345",
  location_kind: "typed",
  has_location_link: false,
  assigned_name: null,
  ...over,
});
const board: Board = {
  server_time: "2026-11-22T10:45:00Z",
  completed_today: 2,
  stages: [
    { id: id(50), name: "New", tag: "new", colour: null },
    { id: id(51), name: "Packing", tag: "ready", colour: null },
  ],
  jobs: [
    job(1, { is_pending_lead: true, stage_id: null, entered_at: "2026-11-22T10:40:00Z" }),
    job(2, { is_pending_lead: true, stage_id: null, entered_at: "2026-11-22T10:20:00Z" }),
    job(3, {}),
  ],
};

function home(actions = {}, extra: Partial<React.ComponentProps<typeof WorkspaceHome>> = {}) {
  return render(
    <WorkspaceHome
      workspaces={[
        {
          id: id(70),
          name: "Delivery",
          type: "product_delivery",
          isPendingLeadsOn: true,
          branchIds: [id(90)],
        },
      ]}
      branches={[{ id: id(90), name: "Main" }]}
      buttons={[]}
      workspaceId={id(70)}
      branchId={null}
      initialBoard={board}
      canCreate
      canConfirm
      canCancel
      countryCode="+91"
      categories={[
        {
          id: id(80),
          name: "Customer cancelled",
          is_text_required: false,
          is_active: true,
          sort_order: 10,
        },
        { id: id(81), name: "Other", is_text_required: true, is_active: true, sort_order: 900 },
        {
          id: id(82),
          name: "Old reason",
          is_text_required: false,
          is_active: false,
          sort_order: 20,
        },
      ]}
      actions={{
        refresh: vi.fn(async () => board),
        confirm: vi.fn(async () => ({ ok: true as const, data: undefined })),
        quickEntry: vi.fn(),
        cancel: vi.fn(async () => ({ ok: true as const, data: "cancelled" as const })),
        setLocation: vi.fn(async () => ({ ok: true as const, data: undefined })),
        ...actions,
      }}
      {...extra}
    />,
  );
}

describe("the call-back day on a board card", () => {
  it("prints in the company's date style, never as stored (DL-5410)", () => {
    home(
      {},
      {
        initialBoard: {
          ...board,
          jobs: [job(4, { is_deferred: true, call_back_on: "2026-11-25" })],
        },
      },
    );
    expect(screen.queryByText(/2026-11-25/)).toBeNull();
    expect(screen.getByText(/25 Nov 2026/)).toBeTruthy();
  });
});

describe("workspace home", () => {
  it("shows pending leads first, oldest on top, with a live waiting timer", () => {
    home();
    const leads = screen.getByRole("heading", { name: /Pending leads/ }).closest("section")!;
    const numbers = [...leads.querySelectorAll(".jobs-number")].map((a) => a.textContent);
    expect(numbers).toEqual(["PD-000002", "PD-000001"]);
    // Timers start from the database's time: the oldest lead has waited 25 minutes.
    expect(leads.textContent).toContain("25m 00s");
  });

  it("shows every open stage with both timers on each job", () => {
    home();
    expect(screen.getByRole("heading", { name: /Packing/ })).toBeTruthy();
    const card = screen.getByText("PD-000003").closest("li")!;
    expect(card.textContent).toContain("Since entry");
    expect(card.textContent).toContain("45m 00s");
    expect(card.textContent).toContain("In this stage");
    expect(card.textContent).toContain("15m 00s");
  });

  it("enlarges the first stage and shows the Delivered column last, with the time each order took", () => {
    const withDelivered: Board = {
      ...board,
      me_staff_id: id(1),
      is_delivered_column_on: true,
      delivered: [{ id: id(59), name: "Delivered", tag: "completed", colour: null }],
      delivered_jobs: [job(7, { stage_id: id(59), assigned_staff_id: id(1) })],
    };
    home({}, { initialBoard: withDelivered });
    const first = screen.getByRole("heading", { name: /^New/ }).closest("section")!;
    expect(first.getAttribute("data-kind")).toBe("first");
    const delivered = screen.getByRole("heading", { name: /^Delivered/ }).closest("section")!;
    expect(delivered.getAttribute("data-kind")).toBe("delivered");
    // Entered 10:00, delivered 10:30, looked at from 10:45: the order took 30 minutes, and no
    // timer goes on running after it is delivered (DL-5403).
    expect(delivered.textContent).toContain("Total time30m 00s");
    expect(delivered.textContent).not.toContain("Since entry");
    expect(delivered.textContent).not.toContain("In this stage");
    const order = [...document.querySelectorAll(".jobs-stage")].map((n) =>
      n.getAttribute("data-kind"),
    );
    expect(order).toEqual(["first", "middle", "delivered"]);
  });

  it("has one single-choice filter row (All, Delayed only, Mine), and only the Owner sees the Delivered switch", () => {
    home();
    const row = screen.getByRole("group", { name: "Show orders" });
    const choices = [...row.querySelectorAll("button")].map((b) => b.textContent);
    expect(choices).toEqual(["All", "Delayed only · 0", "Mine"]);
    expect(screen.getByRole("button", { name: "All" }).getAttribute("aria-pressed")).toBe("true");
    // Only the Delivered column is a switch now; the filters are not.
    expect(screen.queryByRole("switch", { name: /Delayed only|Mine/ })).toBeNull();
    expect(screen.queryByRole("switch", { name: /Delivered column/ })).toBeNull();
  });

  it("lists the orders that still have no mobile number, while there are any (P1A-164)", () => {
    const waiting = board.jobs.find((j) => !j.is_pending_lead)!;
    home(
      {},
      {
        initialBoard: {
          ...board,
          jobs: board.jobs.map((j) => ({ ...j, is_number_pending: j.id === waiting.id })),
        },
      },
    );
    fireEvent.click(screen.getByRole("button", { name: "No mobile yet · 1" }));
    const cards = [...document.querySelectorAll(".jobs-stage .jobs-number")].map(
      (n) => n.textContent,
    );
    expect(cards).toEqual([waiting.job_number]);
  });

  it("Delayed only and Mine are one choice: picking one clears the other", () => {
    home();
    fireEvent.click(screen.getByRole("button", { name: /Delayed only/ }));
    expect(screen.getByRole("button", { name: /Delayed only/ }).getAttribute("aria-pressed")).toBe(
      "true",
    );
    fireEvent.click(screen.getByRole("button", { name: "Mine" }));
    expect(screen.getByRole("button", { name: "Mine" }).getAttribute("aria-pressed")).toBe("true");
    expect(screen.getByRole("button", { name: /Delayed only/ }).getAttribute("aria-pressed")).toBe(
      "false",
    );
  });

  it("puts the pending-lead strip between the filter row and the stage columns, with the workspace chip", () => {
    home();
    const strip = document.querySelector(".jobs-pending")!;
    const bar = document.querySelector(".jobs-board__bar")!;
    const stages = document.querySelector(".jobs-stages")!;
    expect(bar.compareDocumentPosition(strip) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(strip.compareDocumentPosition(stages) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(strip.querySelector(".jobs-lead__ws")?.textContent).toBeTruthy();
  });

  it("the Owner switches the Delivered column off", async () => {
    const setDeliveredColumn = vi.fn(async () => ({ ok: true as const, data: undefined }));
    home({ setDeliveredColumn }, { canSwitchDelivered: true });
    await act(async () => {
      fireEvent.click(screen.getByRole("switch", { name: /Delivered column/ }));
    });
    expect(setDeliveredColumn).toHaveBeenCalledWith(
      { workspaceId: id(70), on: false },
      expect.any(String),
    );
  });

  it("Mine keeps only the jobs assigned to me", () => {
    const mine: Board = {
      ...board,
      me_staff_id: id(1),
      jobs: [job(3, { assigned_staff_id: id(1) }), job(4, { assigned_staff_id: id(2) })],
    };
    home({}, { initialBoard: mine });
    expect(screen.getByText("PD-000004")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Mine" }));
    expect(screen.queryByText("PD-000004")).toBeNull();
    expect(screen.getByText("PD-000003")).toBeTruthy();
  });

  it("confirms a lead from the home screen", async () => {
    const confirm = vi.fn(async () => ({ ok: true as const, data: undefined }));
    home({ confirm });
    await act(async () => {
      fireEvent.click(screen.getAllByRole("button", { name: /Accept order/ })[0]!);
    });
    expect(confirm).toHaveBeenCalledWith(id(2), expect.any(String));
  });

  it("shows the number to dial on each pending lead, as a tap-to-call link", () => {
    home();
    const lead = screen.getByText("PD-000002").closest("li")!;
    const dial = lead.querySelector("a.jobs-dial")!;
    expect(dial.getAttribute("href")).toBe("tel:+919847012345");
    expect(dial.textContent).toContain("98470 12345");
    expect(lead.textContent).toContain("Customer 2");
  });

  it("cancels a lead with a company reason and an explanation", async () => {
    const cancel = vi.fn(async () => ({ ok: true as const, data: "cancelled" as const }));
    home({ cancel });
    fireEvent.click(screen.getAllByRole("button", { name: "Cancel" })[0]!);
    const dialog = screen.getByRole("dialog");
    // Switched-off reasons are not offered.
    expect(dialog.textContent).not.toContain("Old reason");
    fireEvent.change(dialog.querySelector("select")!, { target: { value: id(81) } });
    const save = screen.getByRole("button", { name: "Cancel order" }) as HTMLButtonElement;
    expect(save.disabled).toBe(true); // "Other" needs an explanation
    fireEvent.change(dialog.querySelector("textarea")!, { target: { value: "Bought elsewhere" } });
    await act(async () => {
      fireEvent.click(save);
    });
    expect(cancel).toHaveBeenCalledWith(
      {
        jobId: id(2),
        categoryId: id(81),
        text: "Bought elsewhere",
      },
      expect.any(String),
    );
  });

  it("adds the Google Maps link to a lead during the call, before it is accepted", async () => {
    const setLocation = vi.fn(async () => ({ ok: true as const, data: undefined }));
    home({ setLocation });
    fireEvent.click(screen.getAllByRole("button", { name: "Add map link" })[0]!);
    const dialog = screen.getByRole("dialog");
    fireEvent.change(dialog.querySelector("input")!, {
      target: { value: "https://maps.app.goo.gl/abc123" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save link" }));
    });
    expect(setLocation).toHaveBeenCalledWith(
      {
        jobId: id(2),
        kind: "map_link",
        link: "https://maps.app.goo.gl/abc123",
      },
      expect.any(String),
    );
  });

  it("alerts when a new pending lead arrives", async () => {
    vi.useFakeTimers();
    const next: Board = {
      ...board,
      jobs: [...board.jobs, job(4, { is_pending_lead: true, stage_id: null })],
    };
    home({ refresh: vi.fn(async () => next) });
    render(<Toaster />);
    await act(async () => {
      vi.advanceTimersByTime(30_000);
    });
    vi.useRealTimers();
    // It floats over the page (section 25.2) and stays until closed.
    expect(document.querySelector(".hd-toast")?.textContent).toContain(
      "New pending lead waiting (1)",
    );
    act(() => toast.clear());
  });
});

describe("Quick Entry: a changed number is asked about again (DL-5952)", () => {
  const start = async () => {
    const submit = vi.fn(async (input: { mobile: string | null }) =>
      input.mobile?.endsWith("45")
        ? {
            ok: false as const,
            errors: [],
            duplicates: [{ id: id(4), job_number: "LS-000004" }],
          }
        : { ok: true as const, data: { jobs: [{ id: id(5), job_number: "LS-000005" }] } },
    );
    render(
      <QuickEntryDialog
        countryCode="+91"
        button={{ id: id(1), label: "Emergency" }}
        branchId={id(2)}
        onClose={() => {}}
        onDone={() => {}}
        submit={submit as never}
      />,
    );
    fireEvent.change(screen.getByRole("textbox", { name: /mobile/i }), {
      target: { value: "9847012345" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Add" }));
    });
    fireEvent.change(screen.getByLabelText(/^Why is this a new job/), {
      target: { value: "Second visit" },
    });
    return submit;
  };

  it("takes the warning and its reason away with the number they were about", async () => {
    const submit = await start();
    fireEvent.change(screen.getByRole("textbox", { name: /mobile/i }), {
      target: { value: "9847012346" },
    });
    expect(screen.queryByText("LS-000004", { exact: false })).toBeNull();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Add" }));
    });
    expect(submit).toHaveBeenLastCalledWith(
      expect.objectContaining({ duplicateReason: null }),
      expect.any(String),
    );
  });

  it("says that nothing was saved when the number changed before the answer came", async () => {
    let answer: (r: unknown) => void = () => {};
    render(
      <QuickEntryDialog
        countryCode="+91"
        button={{ id: id(1), label: "Emergency" }}
        branchId={id(2)}
        onClose={() => {}}
        onDone={() => {}}
        submit={(() => new Promise((done) => (answer = done))) as never}
      />,
    );
    const number = screen.getByRole("textbox", { name: /mobile/i });
    fireEvent.change(number, { target: { value: "9847012345" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Add" }));
    });
    fireEvent.change(number, { target: { value: "9847012346" } });
    await act(async () =>
      answer({ ok: false, errors: [], duplicates: [{ id: id(4), job_number: "LS-000004" }] }),
    );
    expect(screen.queryByText("LS-000004", { exact: false })).toBeNull();
    expect(screen.getByText(/^Not saved: something was changed/)).toBeTruthy();
  });

  it("also when the number is to follow", async () => {
    await start();
    fireEvent.click(screen.getByRole("switch"));
    expect(screen.queryByText("LS-000004", { exact: false })).toBeNull();
  });
});

describe("duplicate guard", () => {
  it("links the open job and continues only with a reason", () => {
    const onContinue = vi.fn();
    render(
      <DuplicateWarning
        duplicates={[{ id: id(4), job_number: "LS-000004" }]}
        busy={false}
        onBack={vi.fn()}
        onContinue={onContinue}
      />,
    );
    expect(screen.getByRole("link", { name: /LS-000004/ }).getAttribute("href")).toBe(
      `/jobs/${id(4)}`,
    );
    const go = screen.getByRole("button", { name: "Continue anyway" }) as HTMLButtonElement;
    expect(go.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/Why is this a new job/), {
      target: { value: "  Second sample  " },
    });
    fireEvent.click(go);
    expect(onContinue).toHaveBeenCalledWith("Second sample");
  });
});

describe("job rules", () => {
  it("reads a time typed any way and saves it", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { autoCancelAt: "15:30" } }));
    render(
      <JobSettingsScreen
        autoCancelAt="03:00:00"
        isCompletionAssignedOnly={false}
        canEdit
        save={save}
      />,
    );
    const input = screen.getByDisplayValue("3:00 AM");
    fireEvent.change(input, { target: { value: "3.30pm" } });
    expect(screen.getByText("Reads as 3:30 PM.")).toBeTruthy();
    fireEvent.click(screen.getByRole("switch"));
    // Each section saves on its own (DL-4722): the time's Save leaves the unsaved switch out.
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save cancel time" }));
    });
    expect(save).toHaveBeenLastCalledWith(
      { autoCancelAt: "3.30pm", isCompletionAssignedOnly: false },
      expect.any(String),
    );
    expect(screen.getByText("Not saved yet: press Save in this section.")).toBeTruthy();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save completion rule" }));
    });
    expect(save).toHaveBeenLastCalledWith(
      { autoCancelAt: "3:30 PM", isCompletionAssignedOnly: true },
      expect.any(String),
    );
    expect(screen.getAllByText("Saved")).toHaveLength(2);
  });
});

describe("alert when a day is not closed (DL-5726)", () => {
  it("is saved by the Owner as a time of day", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { at: "09:30" } }));
    render(<DayCloseAlertPanel at="07:00:00" canEdit save={save} />);
    fireEvent.change(screen.getByDisplayValue("7:00 AM"), { target: { value: "9.30am" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save alert time" }));
    });
    expect(save).toHaveBeenCalledWith("9.30am");
    expect(screen.getByDisplayValue("9:30 AM")).toBeTruthy();
  });
  it("shows the time on the company's own clock", () => {
    render(
      <RegionalProvider settings={{ ...FALLBACK_REGIONAL, timeFormat: "24h" }}>
        <DayCloseAlertPanel at="19:30:00" canEdit save={vi.fn()} />
      </RegionalProvider>,
    );
    expect(screen.getByDisplayValue("19:30")).toBeTruthy();
  });
  it("is read only for everyone else", () => {
    render(<DayCloseAlertPanel at="07:00:00" canEdit={false} save={vi.fn()} />);
    expect((screen.getByDisplayValue("7:00 AM") as HTMLInputElement).disabled).toBe(true);
    expect(screen.queryByRole("button", { name: "Save alert time" })).toBeNull();
  });
});

describe("the bill photo check's switch (DL-5741)", () => {
  it("is off at the start, says that it can misread, and is saved by the Super Admin", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { isOn: true } }));
    render(<BillPhotoCheckPanel isOn={false} canEdit save={save} />);
    const sw = screen.getByRole("switch", { name: "Compare photos of the bill with the amount" });
    expect(sw.getAttribute("aria-checked")).toBe("false");
    expect(screen.getByText(/can misread a photo.*the typed amount always counts/i)).toBeTruthy();
    fireEvent.click(sw);
    expect(screen.getByText("Not saved yet: press Save in this section.")).toBeTruthy();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save photo check" }));
    });
    expect(save).toHaveBeenCalledWith(true);
    expect(sw.getAttribute("aria-checked")).toBe("true");
    expect(screen.queryByText("Not saved yet: press Save in this section.")).toBeNull();
  });
  it("says so when the save is refused", async () => {
    const save = vi.fn(async () => ({ ok: false as const, errors: ["not_allowed" as const] }));
    render(<BillPhotoCheckPanel isOn={false} canEdit save={save} />);
    fireEvent.click(screen.getByRole("switch"));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save photo check" }));
    });
    expect(screen.getByRole("alert")).toBeTruthy();
    expect(screen.getByText("Not saved yet: press Save in this section.")).toBeTruthy();
  });
  it("is read only for everyone else", () => {
    render(<BillPhotoCheckPanel isOn canEdit={false} save={vi.fn()} />);
    expect((screen.getByRole("switch") as HTMLButtonElement).disabled).toBe(true);
    expect(screen.queryByRole("button", { name: "Save photo check" })).toBeNull();
  });
});

describe("auto-close orders (DL-2520)", () => {
  it("is off with 11:59 PM by default, and the Owner switches it on with a time", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { at: "23:30" } }));
    render(<AutoClosePanel isOn={false} at="23:59:00" canEdit save={save} />);
    const sw = screen.getByRole("switch");
    expect(sw.getAttribute("aria-checked")).toBe("false");
    const input = screen.getByDisplayValue("11:59 PM");
    fireEvent.change(input, { target: { value: "11.30pm" } });
    fireEvent.click(sw);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save auto-close" }));
    });
    expect(save).toHaveBeenCalledWith({ isOn: true, at: "11.30pm" }, expect.any(String));
    expect(screen.getByDisplayValue("11:30 PM")).toBeTruthy();
  });

  it("is read only for everyone but the Owner", () => {
    render(<AutoClosePanel isOn at="23:59:00" canEdit={false} save={vi.fn()} />);
    expect((screen.getByRole("switch") as HTMLButtonElement).disabled).toBe(true);
    expect(screen.queryByRole("button", { name: "Save auto-close" })).toBeNull();
  });
});

describe("orders in the search at the top (DL-5916)", () => {
  const row = {
    id: id(1),
    job_number: "PD-000001",
    bill_numbers: "KL/77",
    customer_name: "Asha Example",
    workspace_name: "Delivery",
    branch_name: "Main",
    stage_name: "New",
    is_pending_lead: false,
    is_cancelled: false,
    is_completed: false,
    needs_text: "Two boxes",
    requested_on: "2026-12-26",
  };
  it("shows the order, the bill that matched, and that there are more", () => {
    render(<OrdersFound query="KL/77" found={{ rows: [row], has_more: true }} />);
    expect(screen.getByRole("link", { name: "PD-000001" }).getAttribute("href")).toBe(
      `/jobs/${id(1)}`,
    );
    expect(screen.getByText("Bill KL/77")).toBeTruthy();
    expect(screen.getByText("There are more. Type more of the number.")).toBeTruthy();
  });
  it("says that nothing was found, and tells a failure from that", () => {
    const { unmount } = render(<OrdersFound query="PD-9" found={{ rows: [], has_more: false }} />);
    expect(screen.getByText(/No job with this number/)).toBeTruthy();
    unmount();
    render(<OrdersFound query="PD-9" found={null} />);
    expect(screen.getByText(/could not be searched/)).toBeTruthy();
  });
  it("asks for something to search when nothing was typed", () => {
    render(<OrdersFound query=" " found={{ rows: [], has_more: false }} />);
    expect(screen.getByText(/Type at least 2 letters or numbers/)).toBeTruthy();
  });
});
