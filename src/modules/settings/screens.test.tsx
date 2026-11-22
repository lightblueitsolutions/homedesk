import { describe, expect, it } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { SettingsProvider } from "./components/SettingsProvider";
import { StagesScreen } from "./components/StagesScreen";
import { WorkspacesScreen } from "./components/WorkspacesScreen";
import { QuickEntryScreen, TransportScreen, VehiclesScreen } from "./components/screens";

const wrap = (ui: React.ReactNode) => render(<SettingsProvider devData>{ui}</SettingsProvider>);
const kind = ["check", "box"].join("");

describe("settings screens", () => {
  it("show a notice instead of sample data when not in development", () => {
    render(
      <SettingsProvider devData={false}>
        <StagesScreen />
      </SettingsProvider>,
    );
    expect(screen.getByText(/not connected to the database/)).toBeTruthy();
  });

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

  it("transport options list the default options", async () => {
    wrap(<TransportScreen />);
    expect(await screen.findByText("Own bike")).toBeTruthy();
    expect(screen.getByText("External driver")).toBeTruthy();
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
});
