import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { SettingsProvider } from "./components/SettingsProvider";
import { createMemorySettingsRepository, sampleSettingsStore } from "./data/memory";
import { StagesScreen } from "./components/StagesScreen";
import { WorkspacesScreen } from "./components/WorkspacesScreen";
import { WorkspaceScreen, clockText, hhmm } from "./components/WorkspaceScreen";
import {
  CustomFieldsScreen,
  QuickEntryScreen,
  TemplatesScreen,
  TransportScreen,
  VehiclesScreen,
} from "./components/screens";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const wrap = (ui: React.ReactNode) =>
  render(
    <SettingsProvider repository={createMemorySettingsRepository(sampleSettingsStore())}>
      {ui}
    </SettingsProvider>,
  );
const kind = ["check", "box"].join("");

describe("settings screens", () => {
  it("stages: New, Completed and Cancelled have a fixed place; own stages can be added with no minimum", async () => {
    const { container } = wrap(<StagesScreen />);
    await waitFor(() => expect(screen.getAllByText("Fixed place").length).toBe(3));
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
    fireEvent.click(screen.getAllByRole("button", { name: "Add stage" })[0]!);
    const dialog = screen.getByRole("dialog");
    fireEvent.change(within(dialog).getByLabelText(/Stage name/), {
      target: { value: "At the counter" },
    });
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    await waitFor(() => expect(screen.getAllByText("At the counter").length).toBeGreaterThan(0));
  });

  it("workspaces: Pending leads is a toggle per workspace", async () => {
    wrap(<WorkspacesScreen />);
    const sw = await screen.findByRole("switch", { name: /Deliveries: Pending leads/ });
    expect(sw.getAttribute("aria-checked")).toBe("true");
    fireEvent.click(sw);
    await waitFor(() =>
      expect(
        screen
          .getByRole("switch", { name: /Deliveries: Pending leads/ })
          .getAttribute("aria-checked"),
      ).toBe("false"),
    );
  });

  it("workspaces: one that is on at no branch says so, with the way to fix it", async () => {
    const store = sampleSettingsStore();
    const on = store.workspaces!.filter((w) => w.display_name !== "Home visits").map((w) => w.id);
    render(
      <SettingsProvider repository={createMemorySettingsRepository(store)}>
        <WorkspacesScreen offeredIds={on} maySwitchOn />
      </SettingsProvider>,
    );
    const note = await screen.findByText(/Not switched on at any branch yet/);
    expect(note.textContent).toContain("Home visits");
    expect(note.textContent).not.toContain("Deliveries");
    expect(within(note).getByRole("link", { name: "Choose branches" }).getAttribute("href")).toBe(
      "/branches",
    );
  });

  it("workspaces: only the Owner gets the way to switch one on", async () => {
    wrap(<WorkspacesScreen offeredIds={[]} />);
    const note = await screen.findByText(/Not switched on at any branch yet/);
    expect(within(note).queryByRole("link")).toBeNull();
  });

  it("workspaces: says nothing when it is not known where they are on", async () => {
    wrap(<WorkspacesScreen />);
    await screen.findByText("Home visits");
    expect(screen.queryByText(/Not switched on at any/)).toBeNull();
  });

  it("workspaces: lead reminders are a toggle with an interval, only where pending leads are on", async () => {
    wrap(<WorkspacesScreen />);
    const sw = await screen.findByRole("switch", { name: /Deliveries: Lead reminders/ });
    expect(sw.getAttribute("aria-checked")).toBe("true");
    const every = screen.getByLabelText("Deliveries: Remind every") as HTMLSelectElement;
    expect(every.value).toBe("10");
    fireEvent.change(every, { target: { value: "30" } });
    await waitFor(() =>
      expect((screen.getByLabelText("Deliveries: Remind every") as HTMLSelectElement).value).toBe(
        "30",
      ),
    );
    // Home visits has pending leads off: no reminder switch there.
    expect(screen.queryByRole("switch", { name: /Home visits: Lead reminders/ })).toBeNull();
    expect(screen.getByText("Pending leads are off")).toBeTruthy();
    fireEvent.click(screen.getByRole("switch", { name: /Deliveries: Lead reminders/ }));
    await waitFor(() => expect(screen.queryByLabelText("Deliveries: Remind every")).toBeNull());
  });

  it("workspaces: the Owner can rename a workspace; type and prefix are fixed once it has jobs", async () => {
    wrap(<WorkspacesScreen />);
    fireEvent.click(await screen.findByRole("button", { name: "Edit Deliveries" }));
    let dialog = screen.getByRole("dialog");
    expect((within(dialog).getByLabelText(/Type/) as HTMLSelectElement).disabled).toBe(true);
    expect((within(dialog).getByLabelText(/Job number prefix/) as HTMLInputElement).disabled).toBe(
      true,
    );
    expect(within(dialog).getByText(/already has jobs/)).toBeTruthy();
    // Another workspace's name, in another case, is refused.
    fireEvent.change(within(dialog).getByLabelText(/Name/), { target: { value: "home VISITS" } });
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    await waitFor(() =>
      expect(within(dialog).getByRole("alert").textContent).toMatch(/already exists/),
    );
    fireEvent.change(within(dialog).getByLabelText(/Name/), {
      target: { value: " Home delivery " },
    });
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect(await screen.findByText("Home delivery")).toBeTruthy();
    expect(screen.getByText("DL")).toBeTruthy();

    // A workspace with no jobs yet: type and prefix can still be corrected.
    fireEvent.click(screen.getByRole("button", { name: "Edit Home visits" }));
    dialog = screen.getByRole("dialog");
    expect((within(dialog).getByLabelText(/Job number prefix/) as HTMLInputElement).disabled).toBe(
      false,
    );
    expect(within(dialog).queryByText(/already has jobs/)).toBeNull();
    fireEvent.change(within(dialog).getByLabelText(/Job number prefix/), {
      target: { value: "hc" },
    });
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect(await screen.findByText("HC")).toBeTruthy();
  });

  it("quick entry: a 4th button is blocked", async () => {
    wrap(<QuickEntryScreen />);
    await screen.findByText("Quick Entry buttons");
    for (const label of ["One", "Two", "Three"]) {
      fireEvent.click(screen.getAllByRole("button", { name: "Add button" })[0]!);
      const dialog = await screen.findByRole("dialog");
      fireEvent.change(within(dialog).getByLabelText(/Label/), { target: { value: label } });
      fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
      await waitFor(() => expect(screen.getByText(label)).toBeTruthy());
    }
    await waitFor(() =>
      expect(
        (screen.getAllByRole("button", { name: "Add button" })[0] as HTMLButtonElement).disabled,
      ).toBe(true),
    );
    expect(screen.getByText(/already has 3 buttons/)).toBeTruthy();
  });

  it("quick entry: only the branches that offer the workspace are listed and saved (DL-5939)", async () => {
    const store = sampleSettingsStore();
    const [first, second] = store.branches!;
    const ws = store.workspaces![0]!;
    store.branch_workspaces = [
      { id: "o1", workspace_id: ws.id, branch_id: first!.id, is_enabled: true },
      { id: "o2", workspace_id: ws.id, branch_id: second!.id, is_enabled: false },
    ];
    const repo = createMemorySettingsRepository(store);
    render(
      <SettingsProvider repository={repo}>
        <QuickEntryScreen />
      </SettingsProvider>,
    );
    fireEvent.click((await screen.findAllByRole("button", { name: "Add button" }))[0]!);
    const dialog = await screen.findByRole("dialog");
    await within(dialog).findByRole("switch", { name: String(first!.name) });
    expect(within(dialog).queryByRole("switch", { name: String(second!.name) })).toBeNull();
    fireEvent.change(within(dialog).getByLabelText(/Label/), { target: { value: "One" } });
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect((await repo.list("quick_entry_button_branches")).map((l) => l)).toMatchObject([
      { branch_id: first!.id, is_enabled: true },
    ]);
  });

  it("quick entry: a workspace that no branch offers says so", async () => {
    render(
      <SettingsProvider
        repository={createMemorySettingsRepository({
          ...sampleSettingsStore(),
          branch_workspaces: [],
        })}
      >
        <QuickEntryScreen />
      </SettingsProvider>,
    );
    fireEvent.click((await screen.findAllByRole("button", { name: "Add button" }))[0]!);
    expect(await screen.findByText(/None of your branches offers this workspace/)).toBeTruthy();
  });

  it("quick entry: Save again after a half-saved button finishes it, and adds no second one", async () => {
    const repo = createMemorySettingsRepository(sampleSettingsStore());
    const insert = repo.insert.bind(repo);
    let refuse = true;
    repo.insert = (async (table: Parameters<typeof insert>[0], row: Record<string, unknown>) => {
      if (table === "quick_entry_button_branches" && refuse) throw new Error("Not now.");
      return insert(table, row);
    }) as typeof repo.insert;
    render(
      <SettingsProvider repository={repo}>
        <QuickEntryScreen />
      </SettingsProvider>,
    );
    fireEvent.click((await screen.findAllByRole("button", { name: "Add button" }))[0]!);
    const dialog = await screen.findByRole("dialog");
    await within(dialog).findAllByRole("switch");
    fireEvent.change(within(dialog).getByLabelText(/Label/), { target: { value: "One" } });
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    await within(dialog).findByText("Not now.");
    refuse = false;
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect(await repo.list("quick_entry_buttons")).toHaveLength(1);
    expect((await repo.list("quick_entry_button_branches")).length).toBeGreaterThan(0);
  });

  it("vehicles: after a half save, the form shows what was really saved", async () => {
    const store = sampleSettingsStore();
    const [first, second] = store.branches!;
    store.vehicles = [{ id: "v1", name: "Van", vehicle_number: "KL 07 AB 1234", is_active: true }];
    store.vehicle_branches = [
      { id: "l1", vehicle_id: "v1", branch_id: first!.id, is_enabled: true },
    ];
    const repo = createMemorySettingsRepository(store);
    repo.insert = async () => {
      throw new Error("Not now.");
    };
    render(
      <SettingsProvider repository={repo}>
        <VehiclesScreen />
      </SettingsProvider>,
    );
    const open = async () => {
      fireEvent.click(await screen.findByRole("button", { name: "Edit" }));
      return screen.findByRole("dialog");
    };
    let dialog = await open();
    const sw = (b: typeof first) => within(dialog).getByRole("switch", { name: String(b!.name) });
    await waitFor(() => expect(sw(first).getAttribute("aria-checked")).toBe("true"));
    fireEvent.click(sw(first)); // off: saved
    fireEvent.click(sw(second)); // on: refused
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    await within(dialog).findByText("Not now.");
    fireEvent.click(within(dialog).getByRole("button", { name: "Cancel" }));
    dialog = await open();
    await waitFor(() => expect(sw(first).getAttribute("aria-checked")).toBe("false"));
    expect(sw(second).getAttribute("aria-checked")).toBe("false");
  });

  it("transport options list the default options", async () => {
    wrap(<TransportScreen />);
    expect(await screen.findByText("Own bike")).toBeTruthy();
    expect(screen.getByText("External driver")).toBeTruthy();
  });

  it("switching a row off offers Undo, and Undo switches it back (standard 6.1 section 9.10)", async () => {
    wrap(<TransportScreen />);
    await screen.findByText("Own bike");
    const before = screen
      .getAllByRole("switch")
      .find((s) => /Own bike/.test(s.getAttribute("aria-label") ?? ""));
    expect(before?.getAttribute("aria-checked")).toBe("true");
    fireEvent.click(before!);
    expect(await screen.findByText("Own bike switched off.")).toBeTruthy();
    const ownBike = () =>
      screen
        .getAllByRole("switch")
        .find((s) => /Own bike/.test(s.getAttribute("aria-label") ?? ""));
    await waitFor(() => expect(ownBike()?.getAttribute("aria-checked")).toBe("false"));
    fireEvent.click(screen.getByRole("button", { name: "Undo" }));
    await waitFor(() => expect(ownBike()?.getAttribute("aria-checked")).toBe("true"));
    await waitFor(() => expect(screen.queryByText("Own bike switched off.")).toBeNull());
  });

  it("a switch is announced by what it does, never as a picked row", async () => {
    wrap(<TransportScreen />);
    await screen.findByRole("switch", { name: "Own bike: Active" });
    expect(screen.queryByRole("switch", { name: /Select row/ })).toBeNull();
  });

  it("custom fields: Add stands beside the workspace it adds to, and saving says so", async () => {
    wrap(<CustomFieldsScreen />);
    const add = await screen.findByRole("button", { name: "Add field" });
    const bar = add.closest(".settings-toolbar") as HTMLElement;
    expect(within(bar).getByLabelText("Workspace")).toBeTruthy();
    expect(screen.getByText(/can be switched off, not deleted/)).toBeTruthy();
    fireEvent.click(add);
    const dialog = screen.getByRole("dialog");
    fireEvent.change(within(dialog).getByLabelText(/Label|Name/), {
      target: { value: "Gate code" },
    });
    fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    expect(within(dialog).getByRole("button", { name: /Saving/ })).toBeTruthy();
    await screen.findByText("Gate code");
    expect(screen.getAllByRole("status").some((n) => n.textContent === "Saved.")).toBe(true);
    expect(document.querySelector(".hd-saved-tick")).toBeTruthy();
  });

  it("custom fields: without a working workspace it says what to do first", async () => {
    const store = sampleSettingsStore();
    store.workspaces = store.workspaces!.map((w) => ({ ...w, is_active: false }));
    render(
      <SettingsProvider repository={createMemorySettingsRepository(store)}>
        <CustomFieldsScreen />
      </SettingsProvider>,
    );
    const note = await screen.findByText(/Switch on a workspace first/);
    expect(within(note).getByRole("link").getAttribute("href")).toBe("/settings/workspaces");
    expect((screen.getByRole("button", { name: "Add field" }) as HTMLButtonElement).disabled).toBe(
      true,
    );
  });

  it("ready messages: a recurring order message has its own blanks, and is left out with recurring orders off (DL-6109)", async () => {
    const on = wrap(<TemplatesScreen recurring />);
    await screen.findAllByText("Recurring order confirmed");
    fireEvent.click(screen.getAllByRole("button", { name: /^Add/ })[0]!);
    const dialog = within(await screen.findByRole("dialog"));
    expect(dialog.getByText(/\{job number\}/)).toBeTruthy();
    fireEvent.change(dialog.getByLabelText(/^Name/), { target: { value: "Goodbye" } });
    fireEvent.change(dialog.getByRole("combobox"), { target: { value: "plan_ended" } });
    expect(dialog.getByText(/\{how often\}/)).toBeTruthy();
    expect(dialog.queryByText(/\{job number\}/)).toBeNull();
    const text = dialog.getByRole("textbox", { name: /text|message/i });
    fireEvent.change(text, { target: { value: "Hello {customer name}, {job number}" } });
    fireEvent.click(dialog.getByRole("button", { name: "Save" }));
    expect((await dialog.findByRole("alert")).textContent).toContain("does not exist");
    fireEvent.change(text, { target: { value: "Hello {customer name}, it ended on {end date}" } });
    fireEvent.click(dialog.getByRole("button", { name: "Save" }));
    await screen.findByText("Goodbye");
    on.unmount();
    wrap(<TemplatesScreen recurring={false} />);
    await screen.findAllByText("Job received");
    expect(screen.queryByText("Recurring order confirmed")).toBeNull();
    fireEvent.click(screen.getAllByRole("button", { name: /^Add/ })[0]!);
    const options = Array.from(
      ((await screen.findByRole("dialog")).querySelector("select") as HTMLSelectElement).options,
    ).map((o) => o.value);
    expect(options).toContain("custom");
    expect(options).not.toContain("plan_confirmed");
  });

  it("vehicles: a duplicate number written another way is refused", async () => {
    wrap(<VehiclesScreen />);
    const add = async (name: string, number: string) => {
      fireEvent.click(screen.getAllByRole("button", { name: "Add vehicle" })[0]!);
      const dialog = await screen.findByRole("dialog");
      fireEvent.change(within(dialog).getByLabelText(/^Name/), { target: { value: name } });
      fireEvent.change(within(dialog).getByLabelText(/Vehicle number/), {
        target: { value: number },
      });
      fireEvent.click(within(dialog).getByRole("button", { name: "Save" }));
    };
    await add("Van", "KL 07 AB 1234");
    await screen.findByText("KL 07 AB 1234");
    await add("Clone", "kl07-ab1234");
    expect(await screen.findByText(/already exists/)).toBeTruthy();
  });
  it("workspace page: payment is collected at a chosen stage, set by the Owner (DL-1901)", async () => {
    const store = sampleSettingsStore();
    const { container } = render(
      <SettingsProvider repository={createMemorySettingsRepository(store)}>
        <WorkspaceScreen
          workspaceId="w2"
          isOwner
          company={{ autoCancelAt: "03:00:00", isCompletionAssignedOnly: false }}
        />
      </SettingsProvider>,
    );
    await screen.findByRole("heading", { name: "Home visits" });
    expect(screen.getAllByText("Service delivery").length).toBeGreaterThan(0);
    fireEvent.click(screen.getByRole("tab", { name: "Payment" }));
    const at = (await screen.findByLabelText(/Collect payment at/)) as HTMLSelectElement;
    expect(at.value).toBe("");
    // Only working stages are offered: not New, Cancelled or hidden ones.
    const labels = Array.from(at.options).map((o) => o.textContent);
    expect(labels).toEqual([
      "Completed (when the order is finished)",
      "Ready",
      "Dispatched",
      "Started",
    ]);
    const ready = Array.from(at.options).find((o) => o.textContent === "Ready")!.value;
    fireEvent.change(at, { target: { value: ready } });
    await waitFor(() =>
      expect(store.workspaces!.find((w) => w.id === "w2")?.payment_collect_stage_id).toBe(ready),
    );
    await screen.findByText(/Payment is collected at Ready/);
    fireEvent.click(screen.getByRole("switch", { name: /Field staff may take payment/ }));
    await waitFor(() =>
      expect(store.workspaces!.find((w) => w.id === "w2")?.is_field_payment_allowed).toBe(false),
    );
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
  });

  it("workspace page: the Super Admin sets proof of delivery and the team rules (DL-5920)", async () => {
    const store = sampleSettingsStore();
    const w1 = () => store.workspaces!.find((w) => w.id === "w1")!;
    render(
      <SettingsProvider repository={createMemorySettingsRepository(store)}>
        <WorkspaceScreen
          workspaceId="w1"
          isOwner
          company={{ autoCancelAt: "03:00:00", isCompletionAssignedOnly: true }}
        />
      </SettingsProvider>,
    );
    await screen.findByRole("heading", { name: "Deliveries" });
    fireEvent.click(screen.getByRole("tab", { name: "Rules" }));
    fireEvent.change(await screen.findByLabelText(/Proof of delivery/), {
      target: { value: "photo_or_note" },
    });
    await waitFor(() => expect(w1().proof_of_delivery).toBe("photo_or_note"));
    fireEvent.change(screen.getByLabelText(/How the team shares/), {
      target: { value: "set_percentages" },
    });
    await waitFor(() => expect(w1().team_split).toBe("set_percentages"));
    fireEvent.click(screen.getByRole("switch", { name: /Use a lead worker/ }));
    await waitFor(() => expect(w1().is_lead_worker_used).toBe(true));
    // With a lead worker the other choice says nothing, so it is not shown.
    const percent = await screen.findByLabelText(/Lead worker's share/);
    expect(screen.queryByLabelText(/How the team shares/)).toBeNull();
    fireEvent.change(percent, { target: { value: "120" } });
    expect(screen.getByText("Give a whole number from 0 to 100.")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Save changes" })).toHaveProperty("disabled", true);
    fireEvent.change(percent, { target: { value: "70" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(w1().lead_worker_share_percent).toBe(70));
    fireEvent.click(screen.getByRole("switch", { name: /Several staff on one order/ }));
    await waitFor(() => expect(w1().is_team_allowed).toBe(false));
    await waitFor(() =>
      expect(screen.queryByRole("switch", { name: /Use a lead worker/ })).toBeNull(),
    );
  });

  it("workspace page: everyone else reads the proof and team rules only", async () => {
    render(
      <SettingsProvider repository={createMemorySettingsRepository(sampleSettingsStore())}>
        <WorkspaceScreen
          workspaceId="w1"
          isOwner={false}
          company={{ autoCancelAt: "03:00:00", isCompletionAssignedOnly: true }}
        />
      </SettingsProvider>,
    );
    await screen.findByRole("heading", { name: "Deliveries" });
    fireEvent.click(screen.getByRole("tab", { name: "Rules" }));
    expect(await screen.findByLabelText(/Proof of delivery/)).toHaveProperty("disabled", true);
    expect(screen.getByLabelText(/How the team shares/)).toHaveProperty("disabled", true);
    for (const name of [/Several staff on one order/, /Use a lead worker/])
      expect(screen.getByRole("switch", { name })).toHaveProperty("disabled", true);
  });

  it("workspace page: rules follow the company unless the Owner sets them (DL-1902, DL-1904)", async () => {
    const store = sampleSettingsStore();
    render(
      <SettingsProvider repository={createMemorySettingsRepository(store)}>
        <WorkspaceScreen
          workspaceId="w1"
          isOwner
          company={{ autoCancelAt: "03:00:00", isCompletionAssignedOnly: true }}
        />
      </SettingsProvider>,
    );
    await screen.findByRole("heading", { name: "Deliveries" });
    fireEvent.click(screen.getByRole("tab", { name: "Rules" }));
    const who = (await screen.findByLabelText(/Who may complete orders/)) as HTMLSelectElement;
    expect(who.selectedOptions[0]?.textContent).toBe(
      "Same as company (only the assigned field person)",
    );
    fireEvent.change(who, { target: { value: "anyone_allowed" } });
    await waitFor(() =>
      expect(store.workspaces!.find((w) => w.id === "w1")?.completion_rule).toBe("anyone_allowed"),
    );
    const cancel = screen.getByLabelText(/Pending lead auto-cancel time/) as HTMLSelectElement;
    expect(cancel.selectedOptions[0]?.textContent).toBe("Same as company (3:00 AM)");
    fireEvent.change(cancel, { target: { value: "own" } });
    await waitFor(() =>
      expect(store.workspaces!.find((w) => w.id === "w1")?.pending_auto_cancel_at).toBe("03:00"),
    );
    const time = (await screen.findByLabelText("Time for this workspace")) as HTMLInputElement;
    fireEvent.change(time, { target: { value: "05:30" } });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() =>
      expect(store.workspaces!.find((w) => w.id === "w1")?.pending_auto_cancel_at).toBe("05:30"),
    );
  });

  it("workspace page: someone who is not the Owner sees the rules but cannot change them", async () => {
    render(
      <SettingsProvider repository={createMemorySettingsRepository(sampleSettingsStore())}>
        <WorkspaceScreen
          workspaceId="w1"
          isOwner={false}
          company={{ autoCancelAt: "03:00:00", isCompletionAssignedOnly: false }}
        />
      </SettingsProvider>,
    );
    await screen.findByRole("heading", { name: "Deliveries" });
    fireEvent.click(screen.getByRole("tab", { name: "Payment" }));
    expect(
      ((await screen.findByLabelText(/Collect payment at/)) as HTMLSelectElement).disabled,
    ).toBe(true);
    expect(screen.getByText("Only the Owner can change this.")).toBeTruthy();
    fireEvent.click(screen.getByRole("tab", { name: "Rules" }));
    expect(
      ((await screen.findByLabelText(/Who may complete orders/)) as HTMLSelectElement).disabled,
    ).toBe(true);
  });

  it("workspace page: the pipeline tab shows this workspace's stages only, and marks the payment stage", async () => {
    const store = sampleSettingsStore();
    const ready = store.workspace_stages!.find(
      (s) => s.workspace_id === "w1" && s.name === "Ready",
    )!;
    store.workspaces!.find((w) => w.id === "w1")!.payment_collect_stage_id = ready.id;
    render(
      <SettingsProvider repository={createMemorySettingsRepository(store)}>
        <WorkspaceScreen
          workspaceId="w1"
          isOwner
          company={{ autoCancelAt: "03:00:00", isCompletionAssignedOnly: false }}
        />
      </SettingsProvider>,
    );
    await screen.findByRole("heading", { name: "Deliveries" });
    fireEvent.click(screen.getByRole("tab", { name: "Pipeline" }));
    await screen.findByText("Payment collected here");
    expect(screen.queryByLabelText("Workspace")).toBeNull();
    expect(screen.getAllByText("Out for delivery").length).toBeGreaterThan(0);
    expect(screen.queryByText("Started")).toBeNull();
  });

  it("workspace page: times read plainly", () => {
    expect(hhmm("03:00:00")).toBe("03:00");
    expect(hhmm(null)).toBeNull();
    expect(clockText("03:00")).toBe("3:00 AM");
    expect(clockText("15:30")).toBe("3:30 PM");
    expect(clockText("00:05")).toBe("12:05 AM");
  });
});
