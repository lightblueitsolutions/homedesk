// The save button reads Save -> Saving… -> Saved, and a green tick shows at the top right of the
// card where something was saved (Ibrahim, 20 Dec 2026). No separate "Saved." note.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { useState } from "react";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ActionButton, SavedSignal, SectionSave, isSavedNote } from "@/core/ui";

const ticks = () => document.querySelectorAll(".hd-saved-tick");

afterEach(() => {
  document.querySelectorAll(".hd-saved-tick").forEach((n) => n.remove());
  vi.useRealTimers();
});

function Screen({ answer }: { answer: { ok: boolean } }) {
  const [saved, setSaved] = useState(false);
  const [name, setName] = useState("");
  return (
    <section className="hd-card" data-testid="card">
      <input aria-label="Name" value={name} onChange={(e) => setName(e.target.value)} />
      <ActionButton
        variant="primary"
        done={saved}
        onAction={async () => {
          setSaved(false);
          await Promise.resolve();
          setSaved(answer.ok);
        }}
      >
        Save
      </ActionButton>
    </section>
  );
}

describe("save button and green tick", () => {
  it("reads Saved and shows one green tick only when the save worked", async () => {
    render(<Screen answer={{ ok: true }} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button"));
    });
    const btn = screen.getByRole("button");
    expect(btn.textContent).toBe("Saved");
    expect(btn.dataset.state).toBe("done");
    expect(ticks()).toHaveLength(1);
    expect(ticks()[0]!.getAttribute("aria-hidden")).toBe("true");
    // Screen readers hear the button's own words.
    expect(btn.querySelector("[aria-live='polite']")?.textContent).toBe("Saved");
  });

  it("a refused save stays on Save, with no tick", async () => {
    render(<Screen answer={{ ok: false }} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button"));
    });
    expect(screen.getByRole("button").textContent).toBe("Save");
    expect(ticks()).toHaveLength(0);
  });

  it("goes back to Save as soon as a box in the card is changed", async () => {
    render(<Screen answer={{ ok: true }} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save" }));
    });
    expect(screen.getByRole("button").textContent).toBe("Saved");
    fireEvent.change(screen.getByLabelText("Name"), { target: { value: "A" } });
    expect(screen.getByRole("button").textContent).toBe("Save");
  });

  it("goes back to Save after a moment, and the tick goes", async () => {
    vi.useFakeTimers();
    render(<Screen answer={{ ok: true }} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button"));
    });
    expect(screen.getByRole("button").textContent).toBe("Saved");
    act(() => {
      vi.advanceTimersByTime(2_100);
    });
    expect(screen.getByRole("button").textContent).toBe("Save");
    expect(ticks()).toHaveLength(0);
  });

  it("SectionSave has no separate Saved note: the button says it", async () => {
    function S() {
      const [busy, setBusy] = useState(false);
      const [saved, setSaved] = useState(false);
      return (
        <SectionSave
          label="Save support contact"
          busy={busy}
          saved={saved}
          dirty={false}
          onSave={() => {
            setBusy(true);
            setTimeout(() => {
              setSaved(true);
              setBusy(false);
            }, 0);
          }}
        />
      );
    }
    render(<S />);
    fireEvent.click(screen.getByRole("button"));
    expect(screen.getByRole("button").textContent).toBe("Saving…");
    expect(await screen.findByText("Saved")).toBeTruthy();
    expect(screen.queryByText("Saved.")).toBeNull();
    // The tick is drawn just after the word shows.
    await waitFor(() => expect(ticks()).toHaveLength(1));
  });

  it("SavedSignal shows the tick and tells screen readers, with no words on screen", () => {
    const { rerender } = render(<SavedSignal show={false} />);
    expect(screen.queryByRole("status")).toBeNull();
    rerender(<SavedSignal show />);
    const status = screen.getByRole("status");
    expect(status.textContent).toBe("Saved.");
    expect(status.className).toContain("hd-sr-only");
    expect(ticks()).toHaveLength(1);
  });

  it("knows a plain saved message from other news", () => {
    expect(isSavedNote({ ok: true, text: "Saved." })).toBe(true);
    expect(isSavedNote({ ok: true, text: "Plan saved." })).toBe(true);
    expect(isSavedNote({ ok: false, text: "Saved." })).toBe(false);
    expect(
      isSavedNote({ ok: true, text: "Password changed. Your other devices are signed out." }),
    ).toBe(false);
  });

  it("with reduce motion on, the tick appears without moving", () => {
    const css = readFileSync(join(process.cwd(), "src/core/ui/saved-tick.css"), "utf8");
    const reduce = css.slice(css.indexOf("prefers-reduced-motion: reduce"));
    expect(reduce).toMatch(/\.hd-saved-tick,\s*\.hd-saved-tick__mark\s*\{\s*animation: none;/);
  });
});
