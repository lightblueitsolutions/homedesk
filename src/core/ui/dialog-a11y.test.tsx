import { useState } from "react";
import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { Button, Dialog } from "@/core/ui";

// Standard 6.1 section 9.11 (DL-3440): every dialog closes with Escape, keeps Tab inside, takes
// focus when it opens and gives it back when it closes.

function Opener({ onClose }: { onClose?: () => void }) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <Button onClick={() => setOpen(true)}>{"Open it"}</Button>
      <Dialog
        open={open}
        title="Change name"
        onClose={() => {
          onClose?.();
          setOpen(false);
        }}
        footer={<Button onClick={() => setOpen(false)}>{"Save"}</Button>}
      >
        <input aria-label="Name" />
      </Dialog>
    </>
  );
}

describe("dialogs", () => {
  it("move focus in, close with Escape and return focus", () => {
    const closed = vi.fn();
    render(<Opener onClose={closed} />);
    const opener = screen.getByRole("button", { name: "Open it" });
    opener.focus();
    fireEvent.click(opener);
    const dialog = screen.getByRole("dialog");
    expect(dialog).toBeTruthy();
    expect(document.activeElement).toBe(screen.getByLabelText("Name"));
    fireEvent.keyDown(document, { key: "Escape" });
    expect(closed).toHaveBeenCalledTimes(1);
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(document.activeElement).toBe(opener);
  });

  it("are named by their title, so a screen reader says it", () => {
    render(<Opener />);
    fireEvent.click(screen.getByRole("button", { name: "Open it" }));
    expect(screen.getByRole("dialog", { name: "Change name" })).toBeTruthy();
  });

  it("keep Tab and Shift+Tab inside", () => {
    render(<Opener />);
    fireEvent.click(screen.getByRole("button", { name: "Open it" }));
    const save = screen.getByRole("button", { name: "Save" });
    save.focus();
    fireEvent.keyDown(document, { key: "Tab" });
    // From the last control, Tab goes back to the first one in the dialog (its Close button).
    expect(screen.getByRole("dialog").contains(document.activeElement)).toBe(true);
    expect(document.activeElement).not.toBe(save);
    const first = document.activeElement as HTMLElement;
    fireEvent.keyDown(document, { key: "Tab", shiftKey: true });
    expect(document.activeElement).toBe(save);
    expect(first).toBeTruthy();
  });

  it("only the newest of two open dialogs answers Escape", () => {
    const outer = vi.fn();
    const inner = vi.fn();
    render(
      <>
        <Dialog open title="Outer" onClose={outer}>
          <input aria-label="Outer box" />
        </Dialog>
        <Dialog open title="Inner" onClose={inner}>
          <input aria-label="Inner box" />
        </Dialog>
      </>,
    );
    fireEvent.keyDown(document, { key: "Escape" });
    expect(inner).toHaveBeenCalledTimes(1);
    expect(outer).not.toHaveBeenCalled();
  });

  it("a dialog with no way to close ignores Escape", () => {
    render(
      <Dialog open title="Must choose">
        <button type="button">{"Yes"}</button>
      </Dialog>,
    );
    fireEvent.keyDown(document, { key: "Escape" });
    expect(screen.getByText("Must choose")).toBeTruthy();
  });
});
