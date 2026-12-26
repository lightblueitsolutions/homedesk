import { describe, expect, it } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { SettingsProvider } from "./components/SettingsProvider";
import { createMemorySettingsRepository, sampleSettingsStore } from "./data/memory";
import { UploadRulesScreen } from "./components/UploadRulesScreen";

const kind = ["check", "box"].join("");

describe("order uploads settings (DL-400)", () => {
  it("the recurring-order rule is offered with recurring orders on, and left out with them off (DL-6113)", async () => {
    const show = (recurring: boolean) =>
      render(
        <SettingsProvider repository={createMemorySettingsRepository(sampleSettingsStore())}>
          <UploadRulesScreen recurring={recurring} />
        </SettingsProvider>,
      );
    const on = show(true);
    const rule = within(await screen.findByTestId("upload-rule-recurring"));
    expect(rule.getByRole("switch", { name: "Ask for a photo or file" })).toBeTruthy();
    on.unmount();
    show(false);
    await screen.findByTestId("upload-rule-one_off");
    expect(screen.queryByTestId("upload-rule-recurring")).toBeNull();
  });

  it("orders are switched with toggles only", async () => {
    const repo = createMemorySettingsRepository(sampleSettingsStore());
    const { container } = render(
      <SettingsProvider repository={repo}>
        <UploadRulesScreen />
      </SettingsProvider>,
    );
    const orders = within(await screen.findByTestId("upload-rule-one_off")).getByRole("switch", {
      name: "Ask for a photo or file",
    });
    expect(orders.getAttribute("aria-checked")).toBe("false");
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);

    fireEvent.click(orders);
    const needed = await within(screen.getByTestId("upload-rule-one_off")).findByRole("switch", {
      name: "Needed",
    });
    expect(needed.getAttribute("aria-checked")).toBe("false");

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

  it("the company sets the largest file, 1 to 5 MB, 5 MB by default (DL-409)", async () => {
    const repo = createMemorySettingsRepository(sampleSettingsStore());
    render(
      <SettingsProvider repository={repo}>
        <UploadRulesScreen />
      </SettingsProvider>,
    );
    const card = await screen.findByTestId("upload-rule-one_off");
    fireEvent.click(within(card).getByRole("switch", { name: "Ask for a photo or file" }));
    const largest = (await within(card).findByLabelText("Largest file")) as HTMLSelectElement;
    expect(largest.value).toBe("5");
    expect(Array.from(largest.options).map((o) => o.text)).toEqual([
      "1 MB",
      "2 MB",
      "3 MB",
      "4 MB",
      "5 MB",
    ]);
    expect(within(card).getByLabelText("Most files on one order")).toBeTruthy();
    fireEvent.change(largest, { target: { value: "2" } });
    await waitFor(async () => {
      const rows = await repo.list<{ id: string; order_kind: string; max_file_mb: number }>(
        "workspace_upload_rules",
        { workspace_id: "w1" },
      );
      expect(rows.find((r) => r.order_kind === "one_off")?.max_file_mb).toBe(2);
    });
    await expect(
      repo.update("workspace_upload_rules", "w1-upload-one_off", { max_file_mb: 9 }),
    ).rejects.toThrow();
  });
});
