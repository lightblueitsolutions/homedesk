// React reports state changes made outside act() as warnings unless told this is a test.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

import { useState, type FormEvent } from "react";
import { act } from "react";
import { hydrateRoot, type Root } from "react-dom/client";
import { renderToString } from "react-dom/server";
import { afterEach, describe, expect, it } from "vitest";
import {
  EARLY_INPUT_SCRIPT,
  GIVE_UP_MS,
  isOwned,
  replayEarlyInput,
  startEarlyInputReplay,
  type EarlyInputState,
} from "./early-input";

// DL-3000: what is typed before React takes over a box must reach the screen's state.

type Sent = { name: string; notes: string; kind: string; file: string };

function Form({ onSend }: { onSend: (s: Sent) => void }) {
  const [name, setName] = useState("");
  const [notes, setNotes] = useState("");
  const [kind, setKind] = useState("a");
  const [file, setFile] = useState("");
  const send = (e: FormEvent) => {
    e.preventDefault();
    onSend({ name, notes, kind, file });
  };
  return (
    <form onSubmit={send}>
      <input aria-label="name" value={name} onChange={(e) => setName(e.target.value)} />
      <textarea aria-label="notes" value={notes} onChange={(e) => setNotes(e.target.value)} />
      <select aria-label="kind" value={kind} onChange={(e) => setKind(e.target.value)}>
        <option value="a">{"A"}</option>
        <option value="b">{"B"}</option>
      </select>
      <input
        aria-label="file"
        type="file"
        onChange={(e) => setFile(e.target.files?.[0]?.name ?? "")}
      />
      <button type="submit">{"Send"}</button>
      <output>{name}</output>
    </form>
  );
}

type Win = Window & { __hdEarlyInput?: EarlyInputState };
const win = window as Win;
let root: Root | null = null;
let stop: (() => void) | null = null;
let host: HTMLDivElement | null = null;

function serverPage(onSend: (s: Sent) => void) {
  host = document.createElement("div");
  host.innerHTML = renderToString(<Form onSend={onSend} />);
  document.body.appendChild(host);
  delete win.__hdEarlyInput;
  new Function(EARLY_INPUT_SCRIPT)();
  const q = <T extends Element>(label: string) =>
    host!.querySelector(`[aria-label="${label}"]`) as unknown as T;
  return {
    name: q<HTMLInputElement>("name"),
    notes: q<HTMLTextAreaElement>("notes"),
    kind: q<HTMLSelectElement>("kind"),
    file: q<HTMLInputElement>("file"),
    form: host.querySelector("form")!,
  };
}

/** Types as a browser does with no page code running: the text changes, an input event fires. */
function typeEarly(el: HTMLInputElement | HTMLTextAreaElement, text: string) {
  el.value = text;
  el.dispatchEvent(new Event("input", { bubbles: true }));
}

async function hydrate(onSend: (s: Sent) => void, withReplay = true) {
  await act(async () => {
    root = hydrateRoot(host!, <Form onSend={onSend} />);
  });
  if (withReplay) stop = startEarlyInputReplay(win);
  // Let the replay passes and React's own turns run.
  for (let i = 0; i < 5; i += 1) {
    await act(async () => {
      await new Promise((r) => setTimeout(r, 120));
    });
  }
}

afterEach(() => {
  stop?.();
  stop = null;
  act(() => root?.unmount());
  root = null;
  host?.remove();
  host = null;
});

describe("text typed before the page is ready", () => {
  it("is lost without the keeper (the bug this fixes)", async () => {
    const sent: Sent[] = [];
    const f = serverPage((s) => sent.push(s));
    typeEarly(f.name, "Asha");
    await hydrate((s) => sent.push(s), false);
    await act(async () => f.form.requestSubmit());
    expect(f.name.value).toBe("Asha"); // the box still shows it...
    expect(sent.at(-1)?.name).toBe(""); // ...but the screen never heard of it
  });

  it("reaches the screen: boxes, notes, list choice and picked file", async () => {
    const sent: Sent[] = [];
    const f = serverPage((s) => sent.push(s));
    typeEarly(f.name, "Asha");
    typeEarly(f.notes, "Ring twice");
    f.kind.value = "b";
    f.kind.dispatchEvent(new Event("change", { bubbles: true }));
    const picked = new File(["x"], "leads.csv", { type: "text/csv" });
    Object.defineProperty(f.file, "files", { value: [picked], configurable: true });
    f.file.dispatchEvent(new Event("change", { bubbles: true }));
    expect(win.__hdEarlyInput!.touched).toHaveLength(4);

    await hydrate((s) => sent.push(s));
    expect(host!.querySelector("output")!.textContent).toBe("Asha");
    await act(async () => f.form.requestSubmit());
    expect(sent.at(-1)).toEqual({
      name: "Asha",
      notes: "Ring twice",
      kind: "b",
      file: "leads.csv",
    });
  });

  it("a form sent early is held, then sent once with the typed text", async () => {
    const sent: Sent[] = [];
    const f = serverPage((s) => sent.push(s));
    typeEarly(f.name, "Asha");
    const early = new Event("submit", { bubbles: true, cancelable: true });
    f.form.dispatchEvent(early);
    expect(early.defaultPrevented).toBe(true); // the browser does not send it as an address
    expect(sent).toHaveLength(0);

    await hydrate((s) => sent.push(s));
    expect(sent).toEqual([{ name: "Asha", notes: "", kind: "a", file: "" }]);
  });

  it("a button pressed the moment React is live already sees the typed text", async () => {
    // The keeper looks every short while, so React can own the boxes a moment before the typed
    // text is handed over. A press in that moment used to save empty boxes (CI, 25 Dec 2026).
    const sent: Sent[] = [];
    const f = serverPage((s) => sent.push(s));
    stop = startEarlyInputReplay(win);
    typeEarly(f.name, "Asha");
    await new Promise((r) => setTimeout(r, 20)); // looked once: React owns nothing yet
    await act(async () => {
      root = hydrateRoot(host!, <Form onSend={(s) => sent.push(s)} />);
    });
    const button = f.form.querySelector("button")!;
    await act(async () => {
      button.dispatchEvent(new Event("pointerdown", { bubbles: true }));
    });
    await act(async () => button.click());
    expect(sent.at(-1)?.name).toBe("Asha");
  });

  it("waits until React has finished with the whole form, not only marked the box", () => {
    // Half way: React has marked the box, but the part of the page it is in is not finished. Handing
    // the text over now loses it, and the redraw empties the other boxes (CI, 25 Dec 2026).
    const f = serverPage(() => {});
    typeEarly(f.name, "Asha");
    const state = win.__hdEarlyInput!;
    const page = { flags: 0, alternate: {}, return: null };
    const part = { flags: 4096, alternate: null as object | null, return: page };
    const box = { flags: 0, alternate: null, return: part };
    Object.assign(f.name, { __reactFiber$half: box });
    expect(isOwned(f.name)).toBe(false);
    expect(replayEarlyInput(state)).toBe(true);
    expect(state.touched).toHaveLength(1);
    part.flags = 0;
    expect(isOwned(f.name)).toBe(true);
    expect(replayEarlyInput(state)).toBe(false);
  });

  it("leaves forms with their own address alone", () => {
    const f = serverPage(() => {});
    f.form.setAttribute("action", "/api/sign-out");
    const early = new Event("submit", { bubbles: true, cancelable: true });
    f.form.dispatchEvent(early);
    expect(early.defaultPrevented).toBe(false);
    expect(win.__hdEarlyInput!.forms).toHaveLength(0);
  });

  it("does not repeat text React already has, and gives up on boxes React never takes", () => {
    const f = serverPage(() => {});
    typeEarly(f.name, "Asha");
    const state = win.__hdEarlyInput!;
    const at = state.touched[0]!.at;
    // Not owned by React yet: kept for later until the give-up time.
    expect(replayEarlyInput(state, at + 10)).toBe(true);
    expect(replayEarlyInput(state, at + GIVE_UP_MS + 1)).toBe(false);
    expect(state.touched).toHaveLength(0);
  });
});
