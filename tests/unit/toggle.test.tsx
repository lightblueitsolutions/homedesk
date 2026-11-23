import { describe, expect, it, vi } from "vitest";
import { useState } from "react";
import { fireEvent, render, screen } from "@testing-library/react";
import { RowToggle, SelectAllToggle, Toggle, ToggleList } from "@/core/ui/toggle";

const kind = ["check", "box"].join("");

describe("Toggle", () => {
  it("renders a switch, never a tick-box, and reports on/off", () => {
    const onChange = vi.fn();
    const { container } = render(
      <Toggle label="Send updates" checked={false} onChange={onChange} />,
    );
    const sw = screen.getByRole("switch", { name: "Send updates" });
    expect(sw.getAttribute("aria-checked")).toBe("false");
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
    fireEvent.click(sw);
    expect(onChange).toHaveBeenCalledWith(true);
  });

  it("shows the label on the left and the switch on the right", () => {
    const { container } = render(<Toggle label="Label" checked onChange={() => {}} />);
    const row = container.querySelector(".hd-toggle-row")!;
    expect(row.firstElementChild?.textContent).toBe("Label");
    expect(row.lastElementChild?.getAttribute("role")).toBe("switch");
  });

  it("does nothing when disabled", () => {
    const onChange = vi.fn();
    render(<Toggle label="Locked" checked disabled onChange={onChange} />);
    fireEvent.click(screen.getByRole("switch"));
    expect(onChange).not.toHaveBeenCalled();
  });

  it("works from the keyboard (button semantics)", () => {
    render(<Toggle label="Key" checked={false} onChange={() => {}} />);
    expect(screen.getByRole("switch").tagName).toBe("BUTTON");
  });
});

describe("ToggleList", () => {
  function Harness() {
    const [state, setState] = useState<Record<string, boolean>>({ a: true, b: false });
    return (
      <ToggleList
        items={[
          { id: "a", label: "Alpha", checked: state.a! },
          { id: "b", label: "Beta", checked: state.b! },
        ]}
        onChange={(id, next) => setState((s) => ({ ...s, [id]: next }))}
      />
    );
  }
  it("turns all on and all off", () => {
    render(<Harness />);
    fireEvent.click(screen.getByText("Turn all on"));
    expect(screen.getAllByRole("switch").map((s) => s.getAttribute("aria-checked"))).toEqual([
      "true",
      "true",
    ]);
    fireEvent.click(screen.getByText("Turn all off"));
    expect(screen.getAllByRole("switch").map((s) => s.getAttribute("aria-checked"))).toEqual([
      "false",
      "false",
    ]);
  });
});

describe("table toggles", () => {
  it("names the row and the header toggle for screen readers", () => {
    render(
      <>
        <SelectAllToggle checked={false} onChange={() => {}} />
        <RowToggle rowLabel="Asha" checked onChange={() => {}} />
      </>,
    );
    expect(screen.getByRole("switch", { name: "Select all" })).toBeTruthy();
    expect(screen.getByRole("switch", { name: "Select row: Asha" })).toBeTruthy();
  });
});

describe("disabled toggle row", () => {
  it("never fades the row's text (axe colour contrast)", async () => {
    const { readFileSync } = await import("node:fs");
    const css = readFileSync("src/core/ui/toggle.css", "utf8");
    const rule = /\.hd-toggle-row\[data-disabled="true"\]\s*\{([^}]*)\}/.exec(css);
    expect(rule).toBeTruthy();
    expect(rule![1]).not.toMatch(/opacity/);
    expect(css).toMatch(
      /\[data-disabled="true"\] \.hd-toggle-row__hint\s*\{\s*color:\s*var\(--ink-muted\)/,
    );
  });
  it("marks the row disabled and blocks changes", () => {
    const onChange = vi.fn();
    const { container } = render(
      <Toggle label="Locked" hint="Why" checked disabled onChange={onChange} />,
    );
    expect(container.querySelector('[data-disabled="true"]')).toBeTruthy();
    fireEvent.click(screen.getByRole("switch"));
    expect(onChange).not.toHaveBeenCalled();
  });
});
