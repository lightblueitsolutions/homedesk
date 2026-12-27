import { describe, expect, it, vi, afterEach } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
vi.mock("./server/actions", () => ({
  saveCompanySwitches: vi.fn(async () => ({ ok: true, data: {} })),
  saveBranchLink: vi.fn(async () => ({
    ok: true,
    data: { link_code: null, code_made_at: "2026-12-11T05:00:00Z" },
  })),
  newLinkCode: vi.fn(async () => ({
    ok: true,
    data: { link_code: "d".repeat(43), code_made_at: "2026-12-11T06:00:00Z" },
  })),
  saveSlotSettings: vi.fn(async () => ({ ok: true, data: {} })),
  bookJobSlot: vi.fn(),
  freeJobSlot: vi.fn(),
  loadFreeSlots: vi.fn(async () => []),
  loadCalendar: vi.fn(async () => []),
}));

const shrink = vi.fn(async (f: File): Promise<Blob | null> =>
  f.name === "broken.jpg" ? null : new Blob([f.name], { type: "image/jpeg" }),
);
vi.mock("./components/shrink-photo", () => ({ shrinkPhoto: (f: File) => shrink(f) }));

const { BookingPage } = await import("./components/BookingPage");
const { BookingSettings } = await import("./components/BookingSettings");
const { JobSlotPanel } = await import("./components/JobSlotPanel");
const { AppointmentsCalendar } = await import("./components/AppointmentsCalendar");
const { loadFreeSlots, loadCalendar } = await import("./server/actions");

const kind = ["check", "box"].join("");
const CODE = "a".repeat(43);
const view = {
  trade_name: "Demo Healthcare",
  branch_phone: "+914840000001",
  phone_code: "+91",
  booking_ahead_days: 14,
  workspaces: [
    {
      id: "w1",
      name: "Home sample collection",
      type: "home_service",
      slots: false,
      ahead_days: 14,
    },
  ],
  needs_pin: true,
  sms_ready: true,
  time_zone: "Asia/Kolkata",
};

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe("the appointments calendar", () => {
  it("keeps what was booked on a day that is closed now, and says so (DL-5951)", async () => {
    vi.mocked(loadCalendar).mockResolvedValue([
      {
        day: "2026-12-30",
        slots: [
          {
            starts_at: "2026-12-30T09:30:00Z",
            label: "15:00",
            capacity: 1,
            booked: 1,
            is_outside: true,
            jobs: [{ id: "j1", job_number: "LS-000007" }],
          },
        ],
      },
      { day: "2026-12-31", slots: [] },
    ]);
    render(
      <AppointmentsCalendar
        places={[
          { branch_id: "b1", branch_name: "Main", workspace_id: "w1", workspace_name: "Lab" },
        ]}
        today="2026-12-30"
        timeZone="Asia/Kolkata"
      />,
    );
    const booked = await screen.findByRole("link", { name: "LS-000007" });
    const day = booked.closest("section")!;
    expect(day.textContent).toContain("Closed");
    expect(day.textContent).toContain("Outside the opening hours");
    expect(day.textContent).not.toContain("1 of 1");
    expect(screen.getAllByText("Closed")).toHaveLength(2);
  });
});

describe("the time slot on an order", () => {
  it("never says that a day is full when the slots could not be read", async () => {
    const slots = vi.mocked(loadFreeSlots);
    const panel = (
      <JobSlotPanel
        jobId="j"
        today="2026-12-26"
        canChange
        initial={{ slots_on: true, is_open: true, branch_id: "b", workspace_id: "w", slot: null }}
      />
    );
    slots.mockResolvedValueOnce(null);
    render(panel);
    expect((await screen.findByRole("alert")).textContent).toMatch(/could not be loaded/);
    cleanup();
    slots.mockRejectedValueOnce(new Error("offline"));
    render(panel);
    expect((await screen.findByRole("alert")).textContent).toMatch(/could not be loaded/);
  });
});

describe("the customer's booking page", () => {
  it("shows the trade name, HomeDesk and the mobile step, with no tick-box", () => {
    const { container } = render(
      <BookingPage code={CODE} state="open" view={view} timeZone="Asia/Kolkata" />,
    );
    expect(screen.getByText("Demo Healthcare")).toBeTruthy();
    expect(screen.getByText("Powered by HomeDesk")).toBeTruthy();
    expect(screen.getByLabelText("Mobile number")).toBeTruthy();
    expect(container.querySelector(`input[type="${kind}"]`)).toBeNull();
  });

  it("says please call with the branch phone when no SMS can be sent", () => {
    render(
      <BookingPage
        code={CODE}
        state="open"
        view={{ ...view, sms_ready: false }}
        timeZone="Asia/Kolkata"
      />,
    );
    expect(screen.getByText("Please call us to book")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Call +91 484 000 0001" }).getAttribute("href")).toBe(
      "tel:+914840000001",
    );
  });

  it("sends the code and moves to the code step; a hidden field stays empty", async () => {
    const fetchMock = vi.fn(
      async () => new Response(JSON.stringify({ state: "sent", otpId: "o1" })),
    );
    vi.stubGlobal("fetch", fetchMock);
    render(<BookingPage code={CODE} state="open" view={view} timeZone="Asia/Kolkata" />);
    fireEvent.change(screen.getByLabelText("Mobile number"), { target: { value: "9811111111" } });
    fireEvent.click(screen.getByRole("button", { name: "Send code" }));
    await waitFor(() => expect(screen.getByLabelText("6-digit code")).toBeTruthy());
    const call = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(call[0]).toBe(`/api/b/${CODE}/send`);
    const body = JSON.parse(String(call[1].body)) as Record<string, unknown>;
    expect(body.mobile).toBe("+919811111111");
    expect(body.website).toBe("");
  });

  describe("with photos switched on (DL-6420)", () => {
    const photoAnswers: { state: string }[] = [];
    const sent: string[] = [];
    const open = async (photos = true) => {
      photoAnswers.length = 0;
      sent.length = 0;
      vi.stubGlobal(
        "URL",
        Object.assign(URL, { createObjectURL: () => "blob:x", revokeObjectURL: () => {} }),
      );
      vi.stubGlobal(
        "fetch",
        vi.fn(async (url: string) => {
          const what = url.split("/").pop()!;
          sent.push(what);
          const answer = what.startsWith("photo")
            ? (photoAnswers.shift() ?? { state: "ok" })
            : {
                send: { state: "sent", otpId: "o1" },
                verify: { state: "ok" },
                info: {
                  ...view,
                  state: "open",
                  mobile_end: "1111",
                  requests_left: 3,
                  name: "Asha",
                  photos,
                  addresses: [
                    {
                      id: "a1",
                      label: null,
                      label_text: null,
                      address_text: "House 5",
                      landmark: null,
                      pin_code: "682001",
                    },
                  ],
                },
                submit: {
                  state: "thanks",
                  job_number: "PD-1",
                  requested_on: "2026-12-27",
                  slot: null,
                },
              }[what];
          return new Response(JSON.stringify(answer));
        }),
      );
      render(<BookingPage code={CODE} state="open" view={view} timeZone="Asia/Kolkata" />);
      fireEvent.change(screen.getByLabelText("Mobile number"), { target: { value: "9811111111" } });
      fireEvent.click(screen.getByRole("button", { name: "Send code" }));
      fireEvent.change(await screen.findByLabelText("6-digit code"), {
        target: { value: "123456" },
      });
      fireEvent.click(screen.getByRole("button", { name: "Continue" }));
      await screen.findByText("Hello Asha");
    };
    const pick = async (...names: string[]) => {
      fireEvent.change(screen.getByLabelText("Photos (optional)"), {
        target: { files: names.map((n) => new File(["x"], n, { type: "image/jpeg" })) },
      });
      await waitFor(() => expect(shrink).toHaveBeenCalled());
    };

    it("says who sees them, and sends them after the request", async () => {
      await open();
      expect(
        screen.getByText(/Everybody at Demo Healthcare who may open your request can see them/),
      ).toBeTruthy();
      await pick("one.jpg", "two.jpg");
      await waitFor(() =>
        expect(screen.getAllByRole("button", { name: /Remove photo/ })).toHaveLength(2),
      );
      fireEvent.click(screen.getByRole("button", { name: "Remove photo 1" }));
      await waitFor(() =>
        expect(screen.getAllByRole("button", { name: /Remove photo/ })).toHaveLength(1),
      );
      fireEvent.click(screen.getByRole("button", { name: "Send request" }));
      await screen.findByText("Thank you");
      expect(sent.slice(3)).toEqual(["submit", expect.stringMatching(/^photo\?request=/)]);
      expect(screen.getByText(/1 photo was added/)).toBeTruthy();
    });

    it("keeps the request and offers the photo again when it did not go through", async () => {
      await open();
      await pick("one.jpg");
      await screen.findByRole("button", { name: "Remove photo 1" });
      photoAnswers.push({ state: "failed" }, { state: "ok" });
      fireEvent.click(screen.getByRole("button", { name: "Send request" }));
      await screen.findByText("Thank you");
      expect(screen.getByText(/1 photo could not be sent/)).toBeTruthy();
      fireEvent.click(screen.getByRole("button", { name: "Send the photo again" }));
      await screen.findByText(/1 photo was added/);
      expect(screen.queryByText(/could not be sent/)).toBeNull();
    });

    it("takes three at most and says when a file is not a photo", async () => {
      await open();
      await pick("a.jpg", "b.jpg", "c.jpg", "d.jpg");
      await waitFor(() =>
        expect(screen.getAllByRole("button", { name: /Remove photo/ })).toHaveLength(3),
      );
      expect(screen.queryByLabelText("Photos (optional)")).toBeNull();
      fireEvent.click(screen.getByRole("button", { name: "Remove photo 3" }));
      await screen.findByLabelText("Photos (optional)");
      await pick("broken.jpg");
      await screen.findByText(/could not be read as a photo/);
    });

    it("is not there while the branch has it off", async () => {
      await open(false);
      expect(screen.queryByLabelText("Photos (optional)")).toBeNull();
    });
  });

  describe("when the line drops on the way (DL-6233)", () => {
    type Answer = Record<string, unknown> | "lost";
    const queue: Record<string, Answer[]> = {};
    const asked: { what: string; body: Record<string, unknown> }[] = [];
    const open = async (slots = false) => {
      for (const k of Object.keys(queue)) delete queue[k];
      asked.length = 0;
      const ws = [{ ...view.workspaces[0], slots }];
      const usual: Record<string, Answer> = {
        send: { state: "sent", otpId: "o1" },
        verify: { state: "ok" },
        info: {
          ...view,
          workspaces: ws,
          state: "open",
          mobile_end: "1111",
          requests_left: 3,
          name: "Asha",
          addresses: [{ id: "a1", label_text: null, address_text: "House 5", pin_code: "682001" }],
        },
        slots: { state: "open", slots: [{ starts_at: "2026-12-28T05:00:00Z", label: "10:30" }] },
        submit: { state: "thanks", repeat: false, job_number: "PD-1", requested_on: "2026-12-28" },
      };
      vi.stubGlobal(
        "fetch",
        vi.fn(async (url: string, init: RequestInit) => {
          const what = url.split("/").pop()!;
          asked.push({ what, body: JSON.parse(String(init.body)) as Record<string, unknown> });
          const answer = queue[what]?.shift() ?? usual[what];
          if (answer === "lost") throw new TypeError("no connection");
          return new Response(JSON.stringify(answer));
        }),
      );
      render(<BookingPage code={CODE} state="open" view={view} timeZone="Asia/Kolkata" />);
      return usual;
    };
    const prove = async () => {
      fireEvent.change(screen.getByLabelText("Mobile number"), { target: { value: "9811111111" } });
      fireEvent.click(screen.getByRole("button", { name: "Send code" }));
      fireEvent.change(await screen.findByLabelText("6-digit code"), {
        target: { value: "123456" },
      });
      fireEvent.click(screen.getByRole("button", { name: "Continue" }));
    };
    const note = (text: string) =>
      fireEvent.change(screen.getByLabelText("Notes (optional)"), { target: { value: text } });
    const send = () => fireEvent.click(screen.getByRole("button", { name: "Send request" }));

    it("says that the last changes are not in a request that had arrived already", async () => {
      await open();
      await prove();
      await screen.findByText("Hello Asha");
      note("first");
      queue.submit = [
        "lost",
        { state: "thanks", repeat: true, job_number: "PD-1", requested_on: "2026-12-28" },
      ];
      send();
      await screen.findByText("We could not send your request. Try again.");
      note("second");
      send();
      await screen.findByText(/had already reached us before your last changes/);
      expect(screen.getByRole("link", { name: "Call +91 484 000 0001" })).toBeTruthy();
    });

    it("says nothing of the kind when nothing was changed, or when it had not arrived", async () => {
      await open();
      await prove();
      await screen.findByText("Hello Asha");
      queue.submit = [
        "lost",
        { state: "thanks", repeat: true, job_number: "PD-1", requested_on: "2026-12-28" },
      ];
      send();
      await screen.findByText("We could not send your request. Try again.");
      send();
      await screen.findByText("Thank you");
      expect(screen.queryByText(/before your last changes/)).toBeNull();
      cleanup();
      await open();
      await prove();
      await screen.findByText("Hello Asha");
      queue.submit = ["lost"];
      send();
      await screen.findByText("We could not send your request. Try again.");
      note("second");
      send();
      await screen.findByText("Thank you");
      expect(screen.queryByText(/before your last changes/)).toBeNull();
    });

    it("never calls a day full when the times could not be loaded", async () => {
      await open(true);
      queue.slots = [{ state: "failed" }];
      await prove();
      await screen.findByText("The free times could not be loaded. Check your connection.");
      expect(screen.queryByText(/No free times/)).toBeNull();
      fireEvent.click(screen.getByRole("button", { name: "Load the times again" }));
      await screen.findByRole("button", { name: "10:30" });
    });

    it("keeps what was filled in when the session ends, for the same number only", async () => {
      await open(true);
      await prove();
      fireEvent.click(await screen.findByRole("button", { name: "10:30" }));
      note("the blue door");
      queue.submit = [{ state: "expired" }];
      send();
      await screen.findByText(/What you filled in is kept/);
      const before = asked.filter((a) => a.what === "slots").length;
      await prove();
      await screen.findByText("Hello Asha");
      expect(screen.getByLabelText<HTMLTextAreaElement>("Notes (optional)").value).toBe(
        "the blue door",
      );
      await screen.findByRole("button", { name: "10:30" });
      // Typing the number and the code asks for no times.
      expect(asked.filter((a) => a.what === "slots")).toHaveLength(before + 1);
    });

    it("never calls a day full when the page was asked too often", async () => {
      await open(true);
      queue.slots = [{ state: "busy" }];
      queue.info = [{ state: "busy" }];
      await prove();
      await screen.findByText(/The form could not be loaded/);
      fireEvent.click(screen.getByRole("button", { name: "Continue" }));
      await screen.findByText("The free times could not be loaded. Check your connection.");
      expect(screen.queryByText(/No free times/)).toBeNull();
    });

    it("shows a lost first booking of a new customer, also when it was the last one allowed", async () => {
      const usual = await open();
      const info = usual.info as Record<string, unknown>;
      queue.info = [
        { ...info, name: null },
        { ...info, name: "Ravi", requests_left: 0 },
      ];
      queue.submit = [
        "lost",
        { state: "expired" },
        { state: "thanks", repeat: true, job_number: "PD-1", requested_on: "2026-12-28" },
      ];
      await prove();
      fireEvent.change(await screen.findByLabelText("Your name"), { target: { value: "Ravi" } });
      send();
      await screen.findByText("We could not send your request. Try again.");
      send();
      await screen.findByText(/What you filled in is kept/);
      await prove();
      await screen.findByText("Hello Ravi");
      send();
      await screen.findByText("Thank you");
      // Nothing was changed: only the name is known by now.
      expect(screen.queryByText(/before your last changes/)).toBeNull();
    });

    it("keeps no form after a booking, so a new request that finds no session says just that", async () => {
      await open(true);
      await prove();
      fireEvent.click(await screen.findByRole("button", { name: "10:30" }));
      send();
      await screen.findByText("Thank you");
      queue.info = [{ state: "expired" }];
      queue.slots = [{ state: "expired" }];
      const before = asked.filter((a) => a.what === "slots").length;
      fireEvent.click(screen.getByRole("button", { name: "Request something else" }));
      await screen.findByLabelText("Mobile number");
      expect(screen.queryByText(/What you filled in is kept/)).toBeNull();
      expect(asked.filter((a) => a.what === "slots")).toHaveLength(before);
    });

    it("asks for the form again without a new code when only the form did not load", async () => {
      await open();
      queue.info = ["lost"];
      await prove();
      await screen.findByText(/The form could not be loaded/);
      fireEvent.click(screen.getByRole("button", { name: "Continue" }));
      await screen.findByText("Hello Asha");
      expect(asked.filter((a) => a.what === "verify")).toHaveLength(1);
    });
  });

  it("shows closed and not-found states plainly", () => {
    render(<BookingPage code={CODE} state="off" view={{}} timeZone="UTC" />);
    expect(screen.getByText("Booking is closed")).toBeTruthy();
    cleanup();
    render(<BookingPage code={CODE} state="not_found" view={{}} timeZone="UTC" />);
    expect(screen.getByText("Link not found")).toBeTruthy();
  });
});

describe("booking settings", () => {
  const settings = {
    booking_link_on: false,
    appointments_on: true,
    is_owner: false,
    branches: [
      {
        id: "b1",
        name: "Central Clinic",
        trade_name: "Demo Healthcare",
        link: {
          is_on: true,
          code_made_at: "2026-12-10T05:00:00Z",
          workspace_ids: [],
          booking_ahead_days: 14,
          daily_limit_per_mobile: 3,
        },
        workspaces: [
          {
            id: "w1",
            name: "Lab",
            is_slots_on: false,
            slot_minutes: 60,
            jobs_per_slot: 2,
            booking_ahead_days: 14,
          },
        ],
      },
    ],
  };

  it("uses switches only, greys the company switches for non-Owners and shows the link", () => {
    const { container } = render(<BookingSettings initial={settings} />);
    expect(container.querySelector(`input[type="${kind}"]`)).toBeNull();
    const company = screen.getByRole("switch", { name: "Booking link" });
    expect(company.hasAttribute("disabled")).toBe(true);
    expect(screen.getByText("Only the Owner can change these two switches.")).toBeTruthy();
    expect(screen.getByRole("switch", { name: "Use time slots" })).toBeTruthy();
  });

  it("never shows a stored code, and shows a new code once with a copy-now note", async () => {
    const { container } = render(<BookingSettings initial={settings} />);
    expect(container.textContent).not.toContain("/b/");
    expect(screen.getByText(/link was made on 10 Dec 2026/)).toBeTruthy();
    expect(screen.getByText(/keeps only a scrambled copy/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Make a new link" }));
    expect(screen.getByText(/current link stops working at once/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Keep the current link" }));
    expect(screen.queryByText(/current link stops working at once/)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Make a new link" }));
    fireEvent.click(screen.getByRole("button", { name: "Yes, make a new link" }));
    await waitFor(() => expect(screen.getByText(new RegExp(`/b/${"d".repeat(43)}$`))).toBeTruthy());
    expect(screen.getByText(/shown only this once/)).toBeTruthy();
  });

  it("switches photos on for a branch (DL-6420)", async () => {
    render(<BookingSettings initial={settings} />);
    const photos = screen.getByRole("switch", { name: "Customers can add photos" });
    expect(photos.getAttribute("aria-checked")).toBe("false");
    fireEvent.click(photos);
    fireEvent.click(screen.getAllByRole("button", { name: "Save" })[0]!);
    const { saveBranchLink } = await import("./server/actions");
    await waitFor(() =>
      expect(vi.mocked(saveBranchLink)).toHaveBeenLastCalledWith(
        expect.objectContaining({ branchId: "b1", photosOn: true }),
        expect.anything(),
      ),
    );
  });

  it("saving an existing link does not bring a code back", async () => {
    const { container } = render(<BookingSettings initial={settings} />);
    fireEvent.click(screen.getAllByRole("button", { name: "Save" })[0]!);
    await waitFor(() => expect(screen.getByText(/link was made on 11 Dec 2026/)).toBeTruthy());
    expect(container.textContent).not.toContain("/b/");
  });
});
