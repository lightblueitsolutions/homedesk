import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { CustomersProvider, sampleViewer } from "./components/CustomersProvider";
import { AddressSetupProvider } from "@/core/address/AddressSetup";
import { sampleAddressCatalogue, sampleAddressDefaults } from "@/core/address/sample";
import { CustomerDirectory } from "./components/CustomerDirectory";
import { Customer360 } from "./components/Customer360";
import { FlagTypesScreen } from "./components/FlagTypesScreen";
import { ImportScreen } from "./components/ImportScreen";
import { createMemoryCustomersRepository, sampleCustomersStore } from "./data/memory";
import type { Viewer } from "./types";
import { PhoneMaskProvider } from "@/core/phone/PhoneMaskProvider";
import { setBrowserPhoneMask } from "@/core/phone/mask";

const push = vi.fn();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push }),
  usePathname: () => "/customers",
}));

const kind = ["check", "box"].join("");
const C1 = "c0000000-0000-4000-8000-000000000001";

const receptionist: Viewer = {
  ...sampleViewer,
  staffId: "s0000000-0000-4000-8000-000000000003",
  isOwner: false,
  permissions: {
    ...sampleViewer.permissions,
    removeFlag: false,
    changeMobile: false,
    merge: false,
    anonymise: false,
    import: false,
    manageSettings: false,
  },
  label: { singular: "Patient", plural: "Patients" },
};

function wrap(ui: React.ReactNode, viewer: Viewer = sampleViewer, store = sampleCustomersStore()) {
  const repo = createMemoryCustomersRepository(store);
  return {
    store,
    ...render(
      <CustomersProvider repository={repo} viewer={viewer}>
        <AddressSetupProvider catalogue={sampleAddressCatalogue} defaults={sampleAddressDefaults}>
          {ui}
        </AddressSetupProvider>
      </CustomersProvider>,
    ),
  };
}

describe("customer screens", () => {
  it("use the signed-in person's own session through /api/customers, never sample data", async () => {
    const fetchMock = vi.fn(
      async () => new Response(JSON.stringify({ rows: [] }), { status: 200 }),
    );
    vi.stubGlobal("fetch", fetchMock);
    try {
      render(
        <CustomersProvider viewer={sampleViewer}>
          <CustomerDirectory />
        </CustomersProvider>,
      );
      await waitFor(() => expect(fetchMock).toHaveBeenCalled());
      await waitFor(() => expect(fetchMock.mock.calls.length).toBeGreaterThanOrEqual(3));
      const calls = fetchMock.mock.calls as unknown as Array<[string, RequestInit]>;
      expect(calls.every(([url]) => url === "/api/customers")).toBe(true);
      expect(calls.map(([, init]) => JSON.parse(String(init.body)).op)).toContain("find");
      expect(screen.queryByText("Anita")).toBeNull();
    } finally {
      vi.unstubAllGlobals();
    }
  });

  it("after removing details, files still waiting in storage stay visible with Try again (B1)", async () => {
    const store = sampleCustomersStore();
    store.storageDown = true;
    const repo = createMemoryCustomersRepository(store);
    const photo = new File(["x"], "Anita prescription.jpg", { type: "image/jpeg" });
    await repo.addPhoto(C1, photo);
    await repo.anonymise(C1, "Asked to be forgotten", "REMOVE");
    render(
      <CustomersProvider repository={repo} viewer={sampleViewer}>
        <Customer360 id={C1} />
      </CustomersProvider>,
    );
    expect(
      await screen.findByText(/Personal details removed\. 1 stored file is still being deleted/),
    ).toBeTruthy();
    expect(screen.getByText(/Storage did not answer/)).toBeTruthy();
    store.storageDown = false;
    fireEvent.click(screen.getByRole("button", { name: "Try again now" }));
    await waitFor(() => expect(screen.queryByText(/still being deleted/)).toBeNull());
  });

  it("directory: uses the tenant's label, searches by mobile, and has no tick-boxes", async () => {
    const { container } = wrap(<CustomerDirectory />, receptionist);
    expect(screen.getAllByText("Patients").length).toBeGreaterThan(0);
    await waitFor(() =>
      expect(screen.getAllByText("Sample Customer One").length).toBeGreaterThan(0),
    );
    fireEvent.change(screen.getAllByLabelText("Search")[0]!, { target: { value: "98111 00002" } });
    await waitFor(() => expect(screen.queryAllByText("Sample Customer One").length).toBe(0));
    expect(screen.getAllByText("Sample Customer Two").length).toBeGreaterThan(0);
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
    // A receptionist has no Import button.
    expect(screen.queryByRole("button", { name: "Import" })).toBeNull();
  });

  it("directory: prototype columns, Member and Points only when on, filters behind one switch", async () => {
    const store = sampleCustomersStore();
    store.extras = {
      pointsOn: true,
      membersOn: true,
      rows: { [C1]: { orders: 12, points: 640, isMember: true } },
    };
    const repo = createMemoryCustomersRepository(store);
    const { container, unmount } = render(
      <CustomersProvider repository={repo} viewer={receptionist}>
        <CustomerDirectory />
      </CustomersProvider>,
    );
    const table = () => container.querySelector(".cust-dir__table") as HTMLElement;
    await waitFor(() => expect(within(table()).getByText("640")).toBeTruthy());
    for (const h of ["Patient", "Mobile", "Area", "Orders", "Points", "Last order"])
      expect(within(table()).getByRole("columnheader", { name: h })).toBeTruthy();
    expect(within(table()).getByText("12")).toBeTruthy();
    expect(within(table()).getAllByText("Member")).toHaveLength(1);
    expect(screen.getByText("3 patients")).toBeTruthy();
    // Filters are tucked away, but still there and still working.
    expect(screen.queryByLabelText("Branch")).toBeNull();
    fireEvent.click(screen.getByRole("switch", { name: "More filters" }));
    expect(screen.getByLabelText("Branch")).toBeTruthy();
    expect(screen.getByLabelText("Flag")).toBeTruthy();
    expect(screen.getByLabelText("Last order")).toBeTruthy();
    expect(screen.getByLabelText("Sort by")).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Last order"), { target: { value: "never" } });
    fireEvent.click(screen.getByRole("switch", { name: /More filters/ }));
    await waitFor(() => expect(screen.getByText("1 in use")).toBeTruthy());
    await waitFor(() => expect(screen.getByText("1 patient")).toBeTruthy());
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
    unmount();

    // Loyalty off (or a person who may not read it): no Points column, no Member chip.
    store.extras = { pointsOn: false, membersOn: false, rows: store.extras.rows };
    const off = render(
      <CustomersProvider repository={repo} viewer={receptionist}>
        <CustomerDirectory />
      </CustomersProvider>,
    );
    const t2 = () => off.container.querySelector(".cust-dir__table") as HTMLElement;
    await waitFor(() => expect(within(t2()).getByText("12")).toBeTruthy());
    expect(within(t2()).queryByRole("columnheader", { name: "Points" })).toBeNull();
    expect(within(t2()).queryByText("Member")).toBeNull();
  });

  it("quick create: a known mobile shows the existing customer instead of a duplicate form", async () => {
    wrap(<CustomerDirectory />);
    fireEvent.click(await screen.findByRole("button", { name: "Add customer" }));
    const dialog = screen.getByRole("dialog");
    fireEvent.change(within(dialog).getByLabelText(/^Mobile/), {
      target: { value: "+91 98111 00001" },
    });
    await waitFor(() =>
      expect(within(dialog).getByText("This customer already exists")).toBeTruthy(),
    );
    expect(within(dialog).getByText("VIP")).toBeTruthy();
    expect(within(dialog).queryByLabelText(/^Name/)).toBeNull();
    fireEvent.click(within(dialog).getByRole("button", { name: "Open customer" }));
    expect(push).toHaveBeenCalledWith(`/customers/${C1}`);
  });

  it("quick create: a new mobile adds the customer with its address", async () => {
    const { store } = wrap(<CustomerDirectory />);
    fireEvent.click(await screen.findByRole("button", { name: "Add customer" }));
    const dialog = screen.getByRole("dialog");
    fireEvent.change(within(dialog).getByLabelText(/^Mobile/), { target: { value: "9000011111" } });
    await waitFor(() => expect(within(dialog).getByLabelText(/^Name/)).toBeTruthy());
    fireEvent.change(within(dialog).getByLabelText(/^Name/), { target: { value: "New Person" } });
    fireEvent.change(within(dialog).getByLabelText(/^Address line 1/), {
      target: { value: "3 New Road" },
    });
    fireEvent.change(within(dialog).getByLabelText(/^City/), { target: { value: "Kochi" } });
    fireEvent.change(within(dialog).getByLabelText(/^PIN code/), { target: { value: "682 016" } });
    fireEvent.click(within(dialog).getByRole("button", { name: "Add customer" }));
    await waitFor(() => expect(store.customers.some((c) => c.name === "New Person")).toBe(true));
    const added = store.customers.find((c) => c.name === "New Person")!;
    expect(added.mobile).toBe("+919000011111");
    const addr = store.addresses.find((a) => a.customer_id === added.id)!;
    // Standard 12.5: the parts are kept, the one line is written from them, the PIN has no space.
    expect(addr.address_line1).toBe("3 New Road");
    expect(addr.city).toBe("Kochi");
    expect(addr.state_code).toBe("IN-KL");
    expect(addr.country_code).toBe("IN");
    expect(addr.pin_code).toBe("682016");
    expect(addr.address_text).toBe("3 New Road, Kochi, IN-KL");
    expect(store.addresses.find((a) => a.customer_id === added.id)?.location_source).toBe(
      "pincode_centre",
    );
  });

  it("customer 360: a receptionist can add a flag but sees no remove, merge or remove-details actions", async () => {
    wrap(<Customer360 id={C1} />, receptionist);
    await screen.findByRole("heading", { name: "Sample Customer One" });
    expect(screen.queryByRole("button", { name: "Remove" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Merge" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Remove personal details" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Change mobile" })).toBeNull();
    expect(screen.getByRole("button", { name: "Add flag" })).toBeTruthy();
  });

  it('flags: "Do not contact" is a switch, offered only with recurring orders on (DL-6103)', async () => {
    const off = wrap(<FlagTypesScreen />);
    await screen.findByText("Difficult address");
    expect(screen.queryByRole("switch", { name: "Do not contact" })).toBeNull();
    off.unmount();
    const { store } = wrap(<FlagTypesScreen contacts />);
    const row = (await screen.findByText("Difficult address")).closest("li")!;
    const contact = within(row).getByRole("switch", { name: "Do not contact" });
    expect(contact.getAttribute("aria-checked")).toBe("false");
    fireEvent.click(contact);
    await waitFor(() =>
      expect(store.flagTypes.find((f) => f.name === "Difficult address")).toMatchObject({
        stops_contact: true,
        is_active: true,
      }),
    );
  });

  it("customer 360: every way a location was found has its own words (DL-5754)", async () => {
    const { store, unmount } = wrap(<Customer360 id={C1} />);
    const own = store.addresses.filter((a) => a.customer_id === C1)[0]!;
    unmount();
    for (const [source, words] of [
      ["customer_link", "Location shared by the customer"],
      ["map_link", "Location from the map link"],
      ["pin", "Location placed on the map by hand"],
      ["pincode_centre", "Location from the pin code centre"],
    ] as const) {
      Object.assign(own, { latitude: 9.5, longitude: 76.5, location_source: source });
      const view = wrap(<Customer360 id={C1} />, undefined, store);
      await screen.findByRole("heading", { name: "Sample Customer One" });
      fireEvent.click(screen.getByRole("tab", { name: /Address/ }));
      expect(screen.getByText(words, { exact: false })).toBeTruthy();
      view.unmount();
    }
  });

  it("customer 360: the map opens the pinned place, never the middle of a pin code area (DL-6215)", async () => {
    const { store, unmount } = wrap(<Customer360 id={C1} />);
    const own = store.addresses.filter((a) => a.customer_id === C1)[0]!;
    unmount();
    for (const exact of [true, false]) {
      Object.assign(own, {
        latitude: 9.5,
        longitude: 76.5,
        location_source: exact ? "map_link" : "pincode_centre",
      });
      const view = wrap(<Customer360 id={C1} />, undefined, store);
      await screen.findByRole("heading", { name: "Sample Customer One" });
      const tab = screen.queryByRole("tab", { name: /Address/ });
      if (tab) fireEvent.click(tab);
      const href = decodeURIComponent(
        screen.getAllByRole("link", { name: "Open in maps" })[0]!.getAttribute("href")!,
      );
      if (exact) expect(href).toContain("9.5,76.5");
      else {
        expect(href).not.toContain("9.5,76.5");
        expect(href).toContain(`query=${own.address_text}, ${own.pin_code}`);
      }
      view.unmount();
    }
  });

  it("customer 360: the Owner removes a flag only with a reason", async () => {
    const { store } = wrap(<Customer360 id={C1} />);
    await screen.findByRole("heading", { name: "Sample Customer One" });
    fireEvent.click(screen.getByRole("button", { name: "Remove" }));
    const dialog = screen.getByRole("dialog");
    const confirm = within(dialog).getByRole("button", { name: "Remove flag" });
    expect((confirm as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(within(dialog).getByLabelText(/^Reason/), {
      target: { value: "No longer true" },
    });
    fireEvent.click(confirm);
    await waitFor(() =>
      expect(store.flags.find((f) => f.customer_id === C1)?.removed_at).toBeTruthy(),
    );
  });

  it("customer 360: removing personal details needs the word REMOVE", async () => {
    const { store } = wrap(<Customer360 id={C1} />);
    await screen.findByRole("heading", { name: "Sample Customer One" });
    fireEvent.click(screen.getByRole("button", { name: "Remove personal details" }));
    const dialog = screen.getByRole("dialog");
    fireEvent.change(within(dialog).getByLabelText(/^Reason/), {
      target: { value: "Asked to be forgotten" },
    });
    const go = within(dialog).getByRole("button", { name: "Remove for good" }) as HTMLButtonElement;
    fireEvent.change(within(dialog).getByLabelText(/^Type REMOVE/), {
      target: { value: "remove" },
    });
    expect(go.disabled).toBe(true);
    fireEvent.change(within(dialog).getByLabelText(/^Type REMOVE/), {
      target: { value: "REMOVE" },
    });
    fireEvent.click(go);
    await waitFor(() =>
      expect(store.customers.find((c) => c.id === C1)?.status).toBe("anonymised"),
    );
    expect(store.customers.find((c) => c.id === C1)?.name).toBe("Removed Customer");
    expect(store.addresses.find((a) => a.customer_id === C1)?.address_text).toBe("Removed");
  });

  it("customer 360: the details stay while an order or a lead is open, and the page names them (DL-6048)", async () => {
    const store = sampleCustomersStore();
    store.openWork.work = [
      {
        kind: "order",
        id: "d1",
        number: "PD-000041",
        branch_name: "Main branch",
        since: "2026-12-20T05:00:00Z",
        can_open: true,
      },
      {
        kind: "lead",
        id: "l1",
        number: null,
        branch_name: "Second branch",
        since: "2026-12-21T05:00:00Z",
        can_open: false,
      },
    ];
    wrap(<Customer360 id={C1} />, sampleViewer, store);
    await screen.findByRole("heading", { name: "Sample Customer One" });
    fireEvent.click(screen.getByRole("button", { name: "Remove personal details" }));
    const order = await screen.findByRole("link", { name: "PD-000041" });
    expect(order.getAttribute("href")).toBe("/jobs/d1");
    const dialog = screen.getByRole("dialog");
    expect(dialog.textContent).toContain("There is still open work");
    expect(dialog.textContent).toContain("Second branch");
    expect(within(dialog).queryByRole("link", { name: "Lead" })).toBeNull();
    expect(within(dialog).queryByRole("button", { name: "Remove for good" })).toBeNull();
    expect(store.customers.find((c) => c.id === C1)?.status).toBe("active");
  });

  it("customer 360: open work that the person may not see is only counted (DL-6048)", async () => {
    const store = sampleCustomersStore();
    store.openWork.not_shown = 2;
    wrap(<Customer360 id={C1} />, sampleViewer, store);
    await screen.findByRole("heading", { name: "Sample Customer One" });
    fireEvent.click(screen.getByRole("button", { name: "Remove personal details" }));
    await screen.findByText(/^2 more orders or leads are open that you cannot see/);
    const dialog = screen.getByRole("dialog");
    expect(within(dialog).queryAllByRole("listitem")).toHaveLength(0);
    expect(within(dialog).queryByRole("button", { name: "Remove for good" })).toBeNull();
  });
});

describe("file import", () => {
  it("asks which branch the new customers belong to and saves it (DL-5417)", async () => {
    const { store, container } = wrap(<ImportScreen />, {
      ...sampleViewer,
      permissions: { ...sampleViewer.permissions, import: true },
    });
    await waitFor(() => expect(store.branches.length).toBeGreaterThan(1));
    const file = new File(["mobile,name\n9847099001,From a file\n"], "list.csv", {
      type: "text/csv",
    });
    fireEvent.change(container.querySelector("input[type=file]")!, { target: { files: [file] } });
    const pick = (await screen.findByLabelText(/for new customers/i)) as HTMLSelectElement;
    const check = screen.getByRole("button", { name: "Preview" }) as HTMLButtonElement;
    expect(check.disabled).toBe(true);
    fireEvent.change(pick, { target: { value: store.branches[1]!.id } });
    expect(check.disabled).toBe(false);
    fireEvent.click(check);
    fireEvent.click(await screen.findByRole("button", { name: "Import" }));
    await waitFor(() =>
      expect(store.customers.find((c) => c.name === "From a file")?.preferred_branch_id).toBe(
        store.branches[1]!.id,
      ),
    );
  });
});

describe("file import when the branches cannot be read", () => {
  it("says so and imports nothing (DL-5417)", async () => {
    const repo = createMemoryCustomersRepository(sampleCustomersStore());
    const { container } = render(
      <CustomersProvider
        repository={{ ...repo, branches: () => Promise.reject(new Error("offline")) }}
        viewer={{ ...sampleViewer, permissions: { ...sampleViewer.permissions, import: true } }}
      >
        <AddressSetupProvider catalogue={sampleAddressCatalogue} defaults={sampleAddressDefaults}>
          <ImportScreen />
        </AddressSetupProvider>
      </CustomersProvider>,
    );
    expect(await screen.findByText(/could not be read/)).toBeTruthy();
    const file = new File(["mobile,name\n9847099002,Nowhere\n"], "list.csv", { type: "text/csv" });
    fireEvent.change(container.querySelector("input[type=file]")!, { target: { files: [file] } });
    const check = (await screen.findByRole("button", { name: "Preview" })) as HTMLButtonElement;
    expect(check.disabled).toBe(true);
    // The reason stays on the screen next to the greyed button.
    expect(screen.getByText(/could not be read/)).toBeTruthy();
  });
});

describe("when the company hides phone numbers (DL-3471)", () => {
  const shown = (container: HTMLElement) =>
    container.textContent + [...container.querySelectorAll("input")].map((i) => i.value).join(" ");

  it("the customer page shows only the last four digits, in the heading and in the profile", async () => {
    try {
      const plain = wrap(<Customer360 id={C1} />);
      await plain.findByRole("heading", { level: 1 });
      const mobile = (await plain.store.customers.find((c) => c.id === C1))!.mobile!;
      const local = mobile.slice(-10);
      const digits = (el: HTMLElement) => shown(el).replace(/\D/g, "");
      await waitFor(() => expect(digits(plain.container)).toContain(local));
      plain.unmount();

      const hidden = wrap(
        <PhoneMaskProvider masked>
          <Customer360 id={C1} />
        </PhoneMaskProvider>,
      );
      await waitFor(() => expect(shown(hidden.container)).toContain(`•••• ${mobile.slice(-4)}`));
      expect(digits(hidden.container)).not.toContain(local);
    } finally {
      setBrowserPhoneMask(false);
    }
  });
});

describe("memory sample follows the database rules", () => {
  it("merge moves everything and the old number finds the kept record", async () => {
    const store = sampleCustomersStore();
    const repo = createMemoryCustomersRepository(store);
    const C2 = "c0000000-0000-4000-8000-000000000002";
    await repo.merge(C1, C2, "Same person");
    expect(store.customers.find((c) => c.id === C2)?.status).toBe("merged");
    expect(store.addresses.filter((a) => a.customer_id === C1 && a.is_default)).toHaveLength(1);
    expect((await repo.byMobile("9811100002"))?.id).toBe(C1);
    await expect(repo.update(C2, { name: "x" })).rejects.toThrow();
  });
  it("import: preview saves nothing; existing mobiles are never overwritten", async () => {
    const store = sampleCustomersStore();
    const repo = createMemoryCustomersRepository(store);
    const rows = [
      { line: 2, mobile: "9811100001", name: "Other Name", alternate_phone: "9811155555" },
      {
        line: 3,
        mobile: "9700000001",
        name: "Fresh",
        address: "1 Road",
        pin_code: "682016",
        flags: "vip",
      },
      { line: 4, mobile: "12", name: "Bad" },
    ];
    const preview = await repo.importRows(rows, true, null);
    expect([preview.new, preview.updated, preview.errors.length]).toEqual([1, 1, 1]);
    expect(store.customers).toHaveLength(3);
    await repo.importRows(rows, false, null);
    expect(store.customers).toHaveLength(4);
    expect(store.customers.find((c) => c.id === C1)?.name).toBe("Sample Customer One");
    expect(store.customers.find((c) => c.id === C1)?.alternate_phone).toBe("+919811155555");
  });
});
