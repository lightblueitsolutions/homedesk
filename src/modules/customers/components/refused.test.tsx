// A refused change never reads "Saved" on its button (DL-5260).
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ReasonDialog } from "./ReasonDialog";
import { FlagTypesScreen } from "./FlagTypesScreen";
import { Customer360 } from "./Customer360";

const { saveFlagType, customer } = vi.hoisted(() => ({
  saveFlagType: vi.fn(),
  customer: { id: "c1", status: "active", name: "Anita", gender: "female", source: "phone" },
}));
const { addFlag, update } = vi.hoisted(() => ({ addFlag: vi.fn(), update: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
vi.mock("./CustomersProvider", () => {
  const t = (key: string) => key;
  const repo = {
    get: async () => ({
      customer: { ...customer },
      addresses: [],
      notes: [],
      flags: [],
      attachments: [],
    }),
    branches: async () => [],
    flagTypes: async () => [{ id: "f1", name: "Careful", tone: "warn", is_active: true }],
    saveFlagType,
    addFlag,
    update,
  };
  const viewer = {
    permissions: { view: true, edit: true, manageSettings: true },
    countryCode: "+91",
  };
  return { useLabelled: () => t, useCustomers: () => ({ repo, viewer }) };
});

afterEach(cleanup);

const button = (name: string) => screen.getByRole("button", { name });

describe("a refused change on the customer screens", () => {
  it("keeps the dialog open with the reason, and the button does not say Saved", async () => {
    const onClose = vi.fn();
    render(
      <ReasonDialog
        open
        title="Remove"
        confirmLabel="Remove it"
        onClose={onClose}
        onConfirm={() => Promise.reject(new Error("Not found."))}
      />,
    );
    fireEvent.change(screen.getByRole("textbox"), { target: { value: "Not needed" } });
    fireEvent.click(button("Remove it"));
    expect((await screen.findByRole("alert")).textContent).toBe("Not found.");
    await waitFor(() => expect(button("Remove it").dataset.state).toBe("idle"));
    expect(onClose).not.toHaveBeenCalled();
  });

  it("a flag type: Saved only after a real save", async () => {
    render(<FlagTypesScreen />);
    const add = "customers.flagTypes.add";
    const type = () =>
      fireEvent.change(screen.getByRole("textbox"), { target: { value: "Careful" } });

    saveFlagType.mockRejectedValueOnce(new Error("Not found."));
    type();
    fireEvent.click(button(add));
    expect((await screen.findByRole("alert")).textContent).toBeTruthy();
    await waitFor(() => expect(button(add).dataset.state).toBe("idle"));

    saveFlagType.mockResolvedValueOnce(undefined);
    fireEvent.click(button(add));
    await waitFor(() => expect(document.querySelector('[data-state="done"]')).toBeTruthy());
  });

  it("adding a flag: Saved only after a real save", async () => {
    render(<Customer360 id="c1" />);
    const add = "customers.flags.addButton";
    const pick = async () =>
      fireEvent.change((await screen.findByRole("option", { name: "Careful" })).parentElement!, {
        target: { value: "f1" },
      });

    addFlag.mockRejectedValueOnce(new Error("Not found."));
    await pick();
    fireEvent.click(button(add));
    expect((await screen.findByRole("alert")).textContent).toBeTruthy();
    await waitFor(() => expect(button(add).dataset.state).toBe("idle"));

    addFlag.mockResolvedValueOnce(undefined);
    await pick();
    fireEvent.click(button(add));
    await waitFor(() => expect(document.querySelector('[data-state="done"]')).toBeTruthy());
  });

  it("the profile: Saved after a real save, with the stored values, and not after a refusal", async () => {
    render(<Customer360 id="c1" />);
    const save = "customers.common.save";
    const name = async (from: string, to: string) =>
      fireEvent.change(await screen.findByDisplayValue(from), { target: { value: to } });

    update.mockRejectedValueOnce(new Error("Not found."));
    await name("Anita", "Anita R");
    fireEvent.click(button(save));
    expect((await screen.findByRole("alert")).textContent).toBeTruthy();
    await waitFor(() => expect(button(save).dataset.state).toBe("idle"));

    // The database keeps the name in its own way: the form then shows what is stored.
    update.mockImplementationOnce(async () => void (customer.name = "Anita Roy"));
    fireEvent.click(button(save));
    await waitFor(() => expect(document.querySelector('[data-state="done"]')).toBeTruthy());
    expect(screen.getByDisplayValue("Anita Roy")).toBeTruthy();
  });
});
