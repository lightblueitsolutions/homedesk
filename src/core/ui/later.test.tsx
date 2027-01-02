import { act, fireEvent, render, screen } from "@testing-library/react";
import { useState, type ComponentType } from "react";
import { hydrateRoot } from "react-dom/client";
import { renderToString } from "react-dom/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { laterPart, laterWindow } from "./later";
import { fetchKnown, laterCode } from "./later-code";

beforeEach(() => void vi.useFakeTimers());
afterEach(() => void vi.useRealTimers());
const wait = (ms: number) => act(async () => void (await vi.advanceTimersByTimeAsync(ms)));
const offline = new Error("offline");

describe("code that comes after the page (DL-6240)", () => {
  it("is fetched by itself once the page stands, and only once", async () => {
    const load = vi.fn(async () => "code");
    const code = laterCode(load, true);
    await wait(1_000);
    expect(load).not.toHaveBeenCalled();
    await wait(500);
    expect(code.now()).toBe("code");
    await code.get();
    await wait(5_000);
    expect(load).toHaveBeenCalledTimes(1);
  });

  it("waits until it is asked for when nobody may need it", async () => {
    const load = vi.fn(async () => "code");
    const code = laterCode(load, false);
    await wait(10_000);
    expect(load).not.toHaveBeenCalled();
    expect(await code.get()).toBe("code");
  });

  it("tries again when it is asked for again, and never gives up on a part that is shown", async () => {
    const load = vi.fn().mockRejectedValueOnce(offline).mockResolvedValue("code");
    const code = laterCode(load, false);
    await expect(code.get()).rejects.toThrow("offline");
    expect(await code.get()).toBe("code");

    const shown = vi.fn().mockRejectedValueOnce(offline).mockRejectedValueOnce(offline);
    shown.mockResolvedValue("part");
    let got = "";
    void laterCode<string>(shown, false)
      .wait()
      .then((v) => (got = v));
    await wait(1_000);
    expect(got).toBe("");
    await wait(2_000);
    expect(got).toBe("part");
  });
});

const Real = ({ onClose }: { onClose: () => void }) => (
  <button onClick={onClose}>{"Close it"}</button>
);

describe("a window that opens on a press", () => {
  it("opens empty at once and fills by itself", async () => {
    const Win = laterWindow(async () => Real);
    render(<Win onClose={() => {}} />);
    expect(screen.getByRole("dialog", { name: "Loading…" })).toBeTruthy();
    await wait(0);
    expect(screen.getByRole("button", { name: "Close it" })).toBeTruthy();
    expect(screen.queryByRole("dialog")).toBeNull();
  });

  it("is there on the press once its code has come", async () => {
    const Win = laterWindow(async () => Real);
    await fetchKnown();
    render(<Win onClose={() => {}} />);
    expect(screen.getByRole("button", { name: "Close it" })).toBeTruthy();
  });

  it("says so without a connection, can be closed, and the next press tries again", async () => {
    const load = vi.fn().mockRejectedValueOnce(offline).mockResolvedValue(Real);
    const Win = laterWindow<{ onClose: () => void }>(load);
    const onClose = vi.fn();
    const first = render(<Win onClose={onClose} />);
    await wait(0);
    expect(screen.getByRole("alert").textContent).toMatch(/connection/i);
    fireEvent.keyDown(screen.getByRole("dialog"), { key: "Escape" });
    expect(onClose).toHaveBeenCalled();
    first.unmount();
    render(<Win onClose={() => {}} />);
    await wait(0);
    expect(screen.getByRole("button", { name: "Close it" })).toBeTruthy();
  });
});

describe("a part that the server draws with the page", () => {
  it("fetches its code only when it is on the page, and keeps what the person did in it", async () => {
    const load = vi.fn(async () => Real);
    const Part = laterPart(load);
    await wait(10_000);
    expect(load).not.toHaveBeenCalled();
    const view = await act(async () => render(<Part onClose={() => {}} />));
    const button = screen.getByRole("button", { name: "Close it" });
    view.rerender(<Part onClose={() => {}} />);
    expect(screen.getByRole("button", { name: "Close it" })).toBe(button);
  });

  it("is in the page's first answer", async () => {
    const Part = laterPart(async () => Real);
    await fetchKnown();
    expect(renderToString(<Part onClose={() => {}} />)).toContain("Close it");
  });

  const Box = ({ title }: { title: string }) => (
    <label>
      {title}
      <input aria-label="Note" />
    </label>
  );
  function Page({ Part }: { Part: ComponentType<{ title: string }> }) {
    const [n, setN] = useState(0);
    return (
      <>
        <button onClick={() => setN(n + 1)}>{"Change"}</button>
        <Part title={`Title ${n}`} />
      </>
    );
  }

  it("keeps what was typed in it before its code came, also when the page changes meanwhile", async () => {
    const Drawn = laterPart(async () => Box);
    await fetchKnown();
    const host = document.body.appendChild(document.createElement("div"));
    host.innerHTML = renderToString(<Page Part={Drawn} />);
    const box = screen.getByLabelText<HTMLInputElement>("Note");

    let arrive!: (box: typeof Box) => void;
    const Part = laterPart(() => new Promise<typeof Box>((done) => (arrive = done)));
    const wrong = vi.fn();
    const root = await act(async () =>
      hydrateRoot(host, <Page Part={Part} />, { onRecoverableError: wrong }),
    );
    box.value = "Ring the bell";
    for (let i = 0; i < 2; i++)
      await act(async () => void fireEvent.click(screen.getByRole("button", { name: "Change" })));
    expect(screen.getByLabelText("Note")).toBe(box);
    expect(box.value).toBe("Ring the bell");

    await act(async () => arrive(Box));
    await wait(1_000);
    expect(screen.getByLabelText("Note")).toBe(box);
    expect(box.value).toBe("Ring the bell");
    // And it follows the page again.
    expect(screen.getByText("Title 2")).toBeTruthy();
    expect(wrong).not.toHaveBeenCalled();
    act(() => root.unmount());
    host.remove();
  });

  it("shows grey lines where the server drew nothing, and says so when nothing comes", async () => {
    const Part = laterPart<{ title: string }>(() => Promise.reject(offline));
    await act(async () => void render(<Part title="Files" />));
    expect(document.querySelector(".hd-skel")).not.toBeNull();
    expect(screen.queryByRole("alert")).toBeNull();
    await wait(10_000);
    expect(screen.getByRole("alert").textContent).toMatch(/has not arrived/);
  });
});
