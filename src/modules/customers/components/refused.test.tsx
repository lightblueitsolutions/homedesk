// A refused change never reads "Saved" on its button (DL-5260).
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ReasonDialog } from "./ReasonDialog";
import { FlagTypesScreen } from "./FlagTypesScreen";

const { saveFlagType } = vi.hoisted(() => ({ saveFlagType: vi.fn() }));
vi.mock("./CustomersProvider", () => {
  const t = (key: string) => key;
  const repo = { flagTypes: () => Promise.resolve([]), saveFlagType };
  const viewer = { permissions: { manageSettings: true } };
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
});
