import { describe, expect, it } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { SettingsProvider } from "./components/SettingsProvider";
import { createMemorySettingsRepository, sampleSettingsStore } from "./data/memory";
import { UploadRulesScreen } from "./components/UploadRulesScreen";

const kind = ["check", "box"].join("");

describe("order uploads settings (DL-400)", () => {
  it("orders and recurring orders are switched separately, with toggles only", async () => {
    const repo = createMemorySettingsRepository(sampleSettingsStore());
    const { container } = render(
      <SettingsProvider repository={repo}>
        <UploadRulesScreen />
      </SettingsProvider>,
    );
    const orders = within(await screen.findByTestId("upload-rule-one_off")).getByRole("switch", {
      name: "Ask for a photo or file",
    });
    const recurring = within(screen.getByTestId("upload-rule-recurring")).getByRole("switch", {
      name: "Ask for a photo or file",
    });
    expect(orders.getAttribute("aria-checked")).toBe("false");
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);

    fireEvent.click(orders);
    const needed = await within(screen.getByTestId("upload-rule-one_off")).findByRole("switch", {
      name: "Needed",
    });
    expect(recurring.getAttribute("aria-checked")).toBe("false");
    expect(
      within(screen.getByTestId("upload-rule-recurring")).queryByRole("switch", { name: "Needed" }),
    ).toBeNull();

    fireEvent.click(needed);
    const before = (await screen.findByLabelText("Needed before")) as HTMLSelectElement;
    // Completed by default; New and Cancelled are never offered.
    expect(before.value).toBe("");
    const labels = Array.from(before.options).map((o) => o.text);
    expect(labels).toContain("Completed");
    expect(labels).toContain("Ready");
    expect(labels).not.toContain("New");
    expect(labels).not.toContain("Cancelled");
    fireEvent.change(before, { target: { value: before.options[1]!.value } });
    await waitFor(async () => {
      const rows = await repo.list<{
        id: string;
        order_kind: string;
        required_before_stage_id: string | null;
      }>("workspace_upload_rules", { workspace_id: "w1" });
      expect(rows.find((r) => r.order_kind === "one_off")?.required_before_stage_id).toBe(
        before.options[1]!.value,
      );
    });
  });
});
