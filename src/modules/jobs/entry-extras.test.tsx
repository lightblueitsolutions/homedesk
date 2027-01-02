import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { AddressSetupProvider } from "@/core/address/AddressSetup";
import { FirstEntryForm, type EntryPayload } from "./components/FirstEntryForm";
import {
  fieldProblem,
  missedKinds,
  saveExtras,
  type EntryExtraActions,
  type EntryField,
  unlinkedFrom,
} from "./entry-extras";

const push = vi.fn();
vi.mock("@/core/maps/count-load", () => ({ countMapLoad: () => Promise.resolve() }));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, refresh: vi.fn(), back: vi.fn() }),
}));
const upload = vi.fn();
vi.mock("./direct-upload", async (real) => ({
  ...(await real<typeof import("./direct-upload")>()),
  uploadDirect: (...a: unknown[]) => upload(...a),
  savePhotoDetail: (_a: unknown, jobId: string, fieldId: string, file: File) =>
    upload("detail", jobId, fieldId, file),
}));

const viewer = {
  staffId: "s",
  isOwner: false,
  permissions: {
    view: true,
    edit: true,
    removeFlag: false,
    changeMobile: false,
    merge: false,
    anonymise: false,
    import: false,
    manageSettings: false,
  },
  label: { singular: "Customer", plural: "Customers" },
  countryCode: "+91",
};
const field = (over: Partial<EntryField> & { id: string; label: string }): EntryField => ({
  type: "text",
  options: null,
  ...over,
});
const fields = [
  field({ id: "f1", label: "Floor" }),
  field({ id: "f2", label: "Weight", type: "number" }),
  field({ id: "f3", label: "Lift", type: "toggle" }),
  field({ id: "f4", label: "Size", type: "dropdown", options: ["Small", "Large"] }),
];
const repairs = {
  id: "x",
  name: "Repairs",
  type: "service" as const,
  isPendingLeadsOn: false,
  branchIds: ["b"],
  fields,
  slotBranchIds: ["b"],
};
const parcels = {
  id: "w",
  name: "Parcels",
  type: "service" as const,
  isPendingLeadsOn: false,
  branchIds: ["b"],
  fields: [field({ id: "f9", label: "Crates" })],
};
const slot = { starts_at: "2026-11-23T05:00:00Z", label: "10:30 AM to 11:00 AM", free: 2 };
const photo = (name = "a.jpg", type = "image/jpeg", size = 1000) => {
  const f = new File(["x"], name, { type });
  Object.defineProperty(f, "size", { value: size });
  return f;
};

let actions: { [K in keyof EntryExtraActions]: ReturnType<typeof vi.fn> };
beforeEach(() => {
  push.mockReset();
  upload.mockReset().mockResolvedValue({ ok: true });
  actions = {
    setValue: vi.fn(async () => ({ ok: true })),
    prepareUpload: vi.fn(),
    abandonUpload: vi.fn(),
    loadSlots: vi.fn(async () => [slot]),
    bookSlot: vi.fn(async () => ({ ok: true })),
  };
});

const addressSetup = {
  catalogue: {
    countries: [
      {
        code: "IN",
        name: "India",
        dialCode: "+91",
        postalPattern: "^[0-9]{6}$",
        postalExample: "560001",
        postalLabel: "pin_code",
        hasStates: false,
      },
    ],
    states: [],
  } as never,
  defaults: { countryCode: "IN", stateCode: "" },
};
const open = (over: Partial<React.ComponentProps<typeof FirstEntryForm>> = {}) => {
  const submit = vi.fn(async (input: EntryPayload) => ({
    ok: true as const,
    data: {
      jobs: input.workspaceIds.map((w, i) => ({
        id: `j-${w}`,
        job_number: `SV-00000${i + 1}`,
        workspace_id: w,
      })),
    },
  }));
  render(
    <AddressSetupProvider {...addressSetup}>
      <FirstEntryForm
        branches={[
          { id: "b", name: "Main" },
          { id: "c", name: "Second" },
        ]}
        workspaces={[repairs, parcels]}
        initialWorkspaceId="x"
        today="2026-11-23"
        lastDay="2026-12-07"
        viewer={viewer}
        submit={submit}
        listPeople={async () => []}
        extras={actions as unknown as EntryExtraActions}
        {...over}
      />
    </AddressSetupProvider>,
  );
  fireEvent.click(screen.getByRole("switch", { name: "At the customer's home" }));
  fireEvent.change(screen.getByLabelText("Mobile"), { target: { value: "9847012345" } });
  fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Asha" } });
  fireEvent.change(document.querySelector("textarea")!, { target: { value: "Fix the pump" } });
  return submit;
};
const save = () =>
  act(async () => {
    fireEvent.click(screen.getByRole("button", { name: "Save entry" }));
  });
const type = (label: string | RegExp, value: string) =>
  fireEvent.change(screen.getByLabelText(label), { target: { value } });

describe("new entry: what is saved after the order (DL-5952)", () => {
  const outside = async (log: { ok: boolean } | "lost") => {
    open({
      checkArea: async () => ({ state: "outside" as const, pin: "682999" }),
      logOutsideArea: (async () => {
        if (log === "lost") throw new Error("no connection");
        return log.ok ? { ok: true, data: { logged: 1 } } : { ok: false, errors: ["not_allowed"] };
      }) as never,
    });
    await save();
    fireEvent.change(await screen.findByLabelText(/^Why take it/), {
      target: { value: "Regular customer" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Take the order anyway" }));
    });
    await waitFor(() => expect(push).toHaveBeenCalled());
    return push.mock.calls[0]![0] as string;
  };

  it("says so when the reason for an address outside the area was not kept", async () => {
    expect(await outside({ ok: false })).toBe("/jobs/j-x?created=1&missed=area");
  });
  it("also when the connection broke off", async () => {
    expect(await outside("lost")).toBe("/jobs/j-x?created=1&missed=area");
  });
  it("says nothing when it was", async () => {
    expect(await outside({ ok: true })).toBe("/jobs/j-x?created=1");
  });

  it("says so when the location link did not reach the order", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string) => {
        if (!url.startsWith("/api/locate/")) throw new Error("not asked here");
        return url === "/api/locate/new_link"
          ? new Response(
              JSON.stringify({
                link: {
                  requestId: "r",
                  url: `https://x.test/l/${"a".repeat(43)}`,
                  expiresAt: "2026-11-24T10:00:00Z",
                  tradeName: "Main",
                  countryCode: "91",
                  mobile: null,
                },
              }),
              { status: 200 },
            )
          : new Response(JSON.stringify({ error: "link_ended" }), { status: 409 });
      }),
    );
    Object.defineProperty(navigator, "clipboard", {
      value: { writeText: vi.fn(async () => undefined) },
      configurable: true,
    });
    // At the customer's home, so that the entry has a location at all.
    open({ locate: { on: true, countryCode: "+91" } });
    fireEvent.click(screen.getByRole("switch", { name: "At the customer's home" }));
    type(/^Address line 1/, "12 Lake Road");
    type(/^City/, "Kochi");
    type(/^PIN code/i, "682001");
    fireEvent.click(screen.getByRole("button", { name: /^Location link/ }));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Copy link" }));
    });
    await save();
    await waitFor(() => expect(push).toHaveBeenCalledWith("/jobs/j-x?created=1&missed=location"));
    vi.unstubAllGlobals();
  });
});

describe("new entry: a changed number is asked about again (DL-5952)", () => {
  it("takes the warning and its reason away with the number they were about", async () => {
    const submit = vi.fn(async (input: EntryPayload) =>
      input.mobile?.endsWith("45")
        ? { ok: false as const, errors: [], duplicates: [{ id: "d", job_number: "SV-000009" }] }
        : { ok: true as const, data: { jobs: [{ id: "j-x", job_number: "SV-000001" }] } },
    );
    open({ submit: submit as never });
    await save();
    fireEvent.change(await screen.findByLabelText(/^Why is this a new job/), {
      target: { value: "Second visit" },
    });
    fireEvent.change(screen.getByLabelText("Mobile"), { target: { value: "9847012346" } });
    expect(screen.queryByText("Open SV-000009")).toBeNull();
    await save();
    expect(submit.mock.calls.at(-1)![0].duplicateReason ?? null).toBeNull();
  });

  it("says that nothing was saved when the number changed before the answer came", async () => {
    let answer: (r: unknown) => void = () => {};
    open({ submit: (() => new Promise((done) => (answer = done))) as never });
    await save();
    fireEvent.change(screen.getByLabelText("Mobile"), { target: { value: "9847012346" } });
    await act(async () =>
      answer({ ok: false, errors: [], duplicates: [{ id: "d", job_number: "SV-000009" }] }),
    );
    expect(screen.queryByText("Open SV-000009")).toBeNull();
    expect(screen.getByText(/^Not saved: something was changed/)).toBeTruthy();
  });
});

describe("new entry: an address outside the area (DL-5952)", () => {
  const home = async (area: (pin: string) => unknown) => {
    const log = vi.fn(async () => ({ ok: true, data: { logged: 1 } }));
    open({
      checkArea: (async (x: { pinCode: string }) => area(x.pinCode)) as never,
      logOutsideArea: log as never,
    });
    fireEvent.click(screen.getByRole("switch", { name: "At the customer's home" }));
    type(/^Address line 1/, "12 Lake Road");
    type(/^City/, "Kochi");
    type(/^PIN code/i, "682999");
    fireEvent.click(screen.getByRole("button", { name: "Typed address only" }));
    await save();
    return log;
  };

  it("asks again when the address changes after the question", async () => {
    const log = await home((pin) => ({ state: "outside", pin }));
    await screen.findByLabelText(/^Why take it/);
    type(/^Why take it/, "Regular customer");
    type(/^PIN code/i, "695999");
    expect(screen.queryByLabelText(/^Why take it/)).toBeNull();
    await save();
    expect(await screen.findByText(/695999/)).toBeTruthy();
    type(/^Why take it/, "Asked for by the manager");
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Take the order anyway" }));
    });
    await waitFor(() => expect(push).toHaveBeenCalled());
    expect(log).toHaveBeenCalledTimes(1);
    expect(log).toHaveBeenCalledWith(
      expect.objectContaining({ pinCode: "695999", reason: "Asked for by the manager" }),
      expect.any(String),
    );
  });

  it("saves nothing when the address changes while the area is looked up", async () => {
    let answer: (r: unknown) => void = () => {};
    await home(() => new Promise((done) => (answer = done)));
    type(/^PIN code/i, "695999");
    await act(async () => answer({ state: "inside", pin: "682999" }));
    expect(screen.getByText(/^Not saved: something was changed/)).toBeTruthy();
    expect(push).not.toHaveBeenCalled();
  });
});

describe("new entry: the workspace's own details", () => {
  it("shows the details of the chosen workspace only", () => {
    open();
    expect(screen.getByLabelText("Floor")).toBeTruthy();
    expect(screen.queryByLabelText("Crates")).toBeNull();
    fireEvent.click(screen.getByRole("switch", { name: "Parcels" }));
    expect(screen.getByLabelText("Crates")).toBeTruthy();
    fireEvent.click(screen.getByRole("switch", { name: "Repairs" }));
    expect(screen.queryByLabelText("Floor")).toBeNull();
  });

  it("saves what was filled on the new order, a number as a number, and leaves the rest alone", async () => {
    open();
    type("Floor", "  3rd ");
    type("Weight", "12.5");
    fireEvent.click(screen.getByRole("switch", { name: "Lift" }));
    await save();
    await waitFor(() => expect(push).toHaveBeenCalled());
    const sent = actions.setValue.mock.calls.map((c) => c[0]);
    expect(sent).toEqual([
      { jobId: "j-x", fieldId: "f1", value: "3rd", reason: null },
      { jobId: "j-x", fieldId: "f2", value: 12.5, reason: null },
      { jobId: "j-x", fieldId: "f3", value: true, reason: null },
    ]);
    expect(push).toHaveBeenCalledWith("/jobs/j-x?created=1");
  });

  it("says on the order what could not be saved, and still keeps the order", async () => {
    actions.setValue.mockResolvedValue({ ok: false, errors: ["value_invalid"] });
    open();
    type("Floor", "3");
    await save();
    await waitFor(() => expect(push).toHaveBeenCalledWith("/jobs/j-x?created=1&missed=details"));
  });

  it("also says that the lead could not be linked, when both went wrong (DL-603)", async () => {
    actions.setValue.mockResolvedValue({ ok: false, errors: ["value_invalid"] });
    const lead = "a0000000-0000-4000-8000-000000000001";
    const next = `/leads/${lead}?unlinked=lead_closed&job=${lead}`;
    open({
      submit: async () => ({
        ok: true as const,
        data: { jobs: [{ id: "j-x", job_number: "SV-000001", workspace_id: "x" }], next },
      }),
    });
    type("Floor", "3");
    await save();
    await waitFor(() =>
      expect(push).toHaveBeenCalledWith(
        `/jobs/j-x?created=1&missed=details&from=${encodeURIComponent(next)}`,
      ),
    );
    expect(unlinkedFrom(next)).toBe(next);
    for (const bad of [undefined, "", "https://example.com", `//x${next}`, "/leads/1?unlinked=a"])
      expect(unlinkedFrom(bad)).toBeNull();
  });

  it("refuses an amount below zero or with three decimals before anything is sent", () => {
    const money = field({ id: "m", label: "Deposit", type: "money" });
    expect(fieldProblem(money, "10.50")).toBe(false);
    expect(fieldProblem(money, "")).toBe(false);
    expect(fieldProblem(money, "-1")).toBe(true);
    expect(fieldProblem(money, "1.234")).toBe(true);
    expect(fieldProblem(field({ id: "n", label: "N", type: "number" }), "-1.234")).toBe(false);
  });
});

describe("new entry: photos", () => {
  const pick = (...files: File[]) =>
    fireEvent.change(screen.getByLabelText("Photos"), { target: { files } });

  it("lists up to five photos, takes one off again, and refuses a sixth", async () => {
    open();
    pick(photo("1.jpg"), photo("2.jpg"), photo("3.jpg"), photo("4.jpg"));
    fireEvent.click(screen.getByRole("button", { name: "Take off 2.jpg" }));
    expect(screen.queryByText("2.jpg")).toBeNull();
    pick(photo("5.jpg"), photo("6.jpg"), photo("7.jpg"));
    expect(screen.getByText("6.jpg")).toBeTruthy();
    expect(screen.queryByText("7.jpg")).toBeNull();
    expect(document.querySelector(".hd-field__error")!.textContent).toContain("5 photos");
    await save();
    await waitFor(() => expect(push).toHaveBeenCalled());
    expect(upload).toHaveBeenCalledTimes(5);
    expect(upload.mock.calls[0]![2]).toMatchObject({ jobId: "j-x", purpose: "job_photo" });
  });

  it("refuses a file that is no photo, or too big, by name", async () => {
    open();
    pick(photo("list.pdf", "application/pdf"));
    expect(document.querySelector(".hd-field__error")!.textContent).toContain("list.pdf");
    pick(photo("big.jpg", "image/jpeg", 6 * 1024 * 1024));
    await waitFor(() =>
      expect(document.querySelector(".hd-field__error")!.textContent).toContain("big.jpg"),
    );
    expect(screen.queryByRole("button", { name: /^Take off/ })).toBeNull();
  });

  it("puts the photos on every order of a trip, and names photos when one did not arrive", async () => {
    upload.mockImplementation(async (_p, _a, meta: { jobId: string }) =>
      meta.jobId === "j-w" ? { ok: false, errors: ["failed"] } : { ok: true },
    );
    const missed = await saveExtras(
      actions as unknown as EntryExtraActions,
      [
        { id: "j-x", workspace_id: "x" },
        { id: "j-w", workspace_id: "w" },
      ],
      [repairs, parcels],
      { values: {}, files: {}, photos: [photo()], slots: {} },
    );
    expect(upload).toHaveBeenCalledTimes(2);
    expect(missed).toEqual({ kinds: ["photos"], jobId: "j-w" });
  });
});

describe("new entry: time slot", () => {
  it("offers the free slots of the chosen day and books the picked one on the order", async () => {
    open();
    await screen.findByRole("button", { name: /10:30 AM/ });
    expect(actions.loadSlots).toHaveBeenLastCalledWith("b", "x", "2026-11-23");
    fireEvent.click(screen.getByRole("button", { name: /10:30 AM/ }));
    // The slot is the time: the free-text window gives way.
    expect(screen.queryByLabelText("Time window")).toBeNull();
    await save();
    await waitFor(() => expect(push).toHaveBeenCalledWith("/jobs/j-x?created=1"));
    expect(actions.bookSlot.mock.calls[0]!.slice(0, 2)).toEqual(["j-x", slot.starts_at]);
  });

  it("forgets the picked slot when the day changes or the customer is not ready", async () => {
    open();
    fireEvent.click(await screen.findByRole("button", { name: /10:30 AM/ }));
    await act(async () => type(/^Requested/, "2026-11-24"));
    expect(screen.getByRole("button", { name: /10:30 AM/ }).getAttribute("aria-pressed")).toBe(
      "false",
    );
    fireEvent.click(screen.getByRole("switch", { name: /not ready/ }));
    expect(screen.queryByRole("button", { name: /10:30 AM/ })).toBeNull();
    await save();
    await waitFor(() => expect(push).toHaveBeenCalled());
    expect(actions.bookSlot).not.toHaveBeenCalled();
  });

  it("says on the order when the slot was taken meanwhile", async () => {
    actions.bookSlot.mockResolvedValue({ ok: false, error: "slot_full" });
    open();
    fireEvent.click(await screen.findByRole("button", { name: /10:30 AM/ }));
    await save();
    await waitFor(() => expect(push).toHaveBeenCalledWith("/jobs/j-x?created=1&missed=slot"));
  });

  it("never says that a day is full when the slots could not be read", async () => {
    actions.loadSlots.mockResolvedValue(null);
    open();
    expect(await screen.findByText(/free slots could not be loaded/)).toBeTruthy();
    expect(screen.queryByText("No free times on this day. Choose another day.")).toBeNull();
  });

  it("shows no slots where the workspace has none", () => {
    open({ initialWorkspaceId: "w" });
    expect(screen.queryByText("Time slot")).toBeNull();
    expect(actions.loadSlots).not.toHaveBeenCalled();
  });
});

describe("what the order page is told", () => {
  it("knows only its own words", () => {
    expect(missedKinds("slot,details,<b>x</b>")).toEqual(["details", "slot"]);
    expect(missedKinds(undefined)).toEqual([]);
  });
});
