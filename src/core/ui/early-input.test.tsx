// React reports state changes made outside act() as warnings unless told this is a test.
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

import { act, Suspense, useState, useSyncExternalStore, type FormEvent } from "react";
import { hydrateRoot, type Root } from "react-dom/client";
import { renderToString } from "react-dom/server";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { afterEach, describe, expect, it } from "vitest";
import {
  EARLY_INPUT_SCRIPT,
  GIVE_UP_MS,
  isOwned,
  replayEarlyInput,
  startEarlyInputReplay,
  type EarlyInputState,
} from "./early-input";
import { ActionButton, Button, Toggle } from "./index";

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

/** Listeners of one run of the script: a script left over from another test would hear every press. */
let scriptListeners: Parameters<typeof document.addEventListener>[] = [];
function runScript() {
  delete win.__hdEarlyInput;
  const add = document.addEventListener.bind(document);
  document.addEventListener = ((...a: Parameters<typeof add>) => {
    scriptListeners.push(a);
    add(...a);
  }) as typeof add;
  new Function(EARLY_INPUT_SCRIPT)();
  document.addEventListener = add;
}

function serverPage(onSend: (s: Sent) => void) {
  host = document.createElement("div");
  host.innerHTML = renderToString(<Form onSend={onSend} />);
  document.body.appendChild(host);
  runScript();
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
  for (const a of scriptListeners) document.removeEventListener(a[0], a[1], a[2]);
  scriptListeners = [];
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

// DL-5900: a button pressed before the page's code runs used to do nothing and say nothing.
describe("a button pressed before the page is ready", () => {
  let acts: string[] = [];

  function Desk() {
    const [mode, setMode] = useState("cash");
    const [on, setOn] = useState(false);
    const [closed, setClosed] = useState(false);
    const [asking, setAsking] = useState(false);
    const [note, setNote] = useState("");
    return (
      <div>
        <button aria-label="upi" type="button" onClick={() => setMode("upi")}>
          <i aria-label="upi icon" />
        </button>
        <button
          aria-label="switch"
          type="button"
          role="switch"
          aria-checked={on}
          onClick={() => setOn(!on)}
        />
        <button
          aria-label="pay"
          type="button"
          onClick={() => acts.push(`paid ${mode} ${on} ${note}`.trim())}
        />
        <button aria-label="full" type="button" onClick={() => setNote("500")} />
        <Button title="remove" icon={<i />} actsAtOnce onClick={() => acts.push("remove")} />
        <ActionButton aria-label="cancel" actsAtOnce onAction={() => acts.push("cancel")}>
          <i />
        </ActionButton>
        <button aria-label="ask" type="button" onClick={() => setAsking(true)} />
        <button aria-label="off" type="button" onClick={() => setClosed(true)} />
        {closed ? null : (
          <button aria-label="gone" type="button" onClick={() => acts.push("gone")} />
        )}
        <a aria-label="link" href="#there" onClick={() => acts.push("link")}>
          {"There"}
        </a>
        <output>{asking ? "asking" : ""}</output>
        {asking ? <div role="dialog" aria-modal="true" /> : null}
        <form
          onSubmit={(e) => {
            e.preventDefault();
            acts.push(`sent ${mode} ${note}`.trim());
          }}
        >
          <input aria-label="note" value={note} onChange={(e) => setNote(e.target.value)} />
          <button aria-label="card" type="button" onClick={() => setMode("card")} />
          <button aria-label="save" type="submit" />
        </form>
        <form
          data-acts-at-once=""
          onSubmit={(e) => {
            e.preventDefault();
            acts.push("spent");
          }}
        >
          <button aria-label="spend" type="submit" />
        </form>
        <Toggle
          ariaLabel="charge"
          actsAtOnce
          checked={false}
          onChange={() => acts.push("charge")}
        />
      </div>
    );
  }
  const get = <T extends HTMLElement>(label: string) =>
    host!.querySelector(`[aria-label="${label}"]`) as unknown as T;

  function open() {
    acts = [];
    host = document.createElement("div");
    host.innerHTML = renderToString(<Desk />);
    document.body.appendChild(host);
    runScript();
  }
  async function start() {
    await act(async () => {
      root = hydrateRoot(host!, <Desk />);
    });
    stop = startEarlyInputReplay(win);
    for (let i = 0; i < 8; i += 1) {
      await act(async () => {
        await new Promise((r) => setTimeout(r, 110));
      });
    }
  }
  it("acts once, also when it was pressed three times", async () => {
    open();
    get("pay").click();
    get("pay").click();
    get("pay").click();
    await start();
    expect(acts).toEqual(["paid cash false"]);
  });

  it("shows that the press was heard until it has acted", async () => {
    open();
    get("upi icon").click();
    expect(get("upi").hasAttribute("data-early-press")).toBe(true);
    await start();
    expect(get("upi").hasAttribute("data-early-press")).toBe(false);
  });

  it("keeps several presses in their order, after what was typed", async () => {
    open();
    typeEarly(get<HTMLInputElement>("note"), "Asha");
    get("upi").click();
    get("switch").click();
    get("pay").click();
    await start();
    expect(acts).toEqual(["paid upi true Asha"]);
  });

  it("text typed after a press is not undone by that press", async () => {
    open();
    get("full").click();
    typeEarly(get<HTMLInputElement>("note"), "100");
    get("pay").click();
    await start();
    expect(acts).toEqual(["paid cash false 100"]);
    expect(get<HTMLInputElement>("note").value).toBe("100");
  });

  it("text typed before a press is what that press acts on, and newer text stays", async () => {
    open();
    typeEarly(get<HTMLInputElement>("note"), "first");
    get("pay").click();
    typeEarly(get<HTMLInputElement>("note"), "second");
    await start();
    expect(acts).toEqual(["paid cash false first"]);
    expect(get<HTMLInputElement>("note").value).toBe("second");
  });

  it("the same button pressed again after more text acts once, with all the text", async () => {
    open();
    typeEarly(get<HTMLInputElement>("note"), "first");
    get("pay").click();
    typeEarly(get<HTMLInputElement>("note"), "second");
    get("pay").click();
    await start();
    expect(acts).toEqual(["paid cash false second"]);
  });

  it("what was typed stays when a press is let go", async () => {
    open();
    typeEarly(get<HTMLInputElement>("note"), "first");
    get("off").click();
    get("gone").click();
    typeEarly(get<HTMLInputElement>("note"), "second");
    get("pay").click();
    await start();
    expect(acts).toEqual([]);
    expect(get<HTMLInputElement>("note").value).toBe("second");
  });

  it("a form waits for the choice pressed before it", async () => {
    open();
    typeEarly(get<HTMLInputElement>("note"), "Asha");
    get("card").click();
    get("save").click();
    await start();
    expect(acts).toEqual(["sent card Asha"]);
  });

  it("a button that is gone by its turn is not pressed, nor anything after it", async () => {
    open();
    get("off").click();
    get("gone").click();
    get("pay").click();
    get("save").click();
    await start();
    expect(acts).toEqual([]);
    expect(host!.querySelector("[data-early-press]")).toBeNull();
    expect(win.__hdEarlyInput!.forms).toHaveLength(0);
  });

  it("a button covered by a window that opened is not pressed", async () => {
    open();
    get("ask").click();
    get("pay").click();
    await start();
    expect(host!.querySelector("output")!.textContent).toBe("asking");
    expect(acts).toEqual([]);
  });

  it("a link is left to the browser", () => {
    open();
    const press = new MouseEvent("click", { bubbles: true, cancelable: true });
    get("link").dispatchEvent(press);
    expect(press.defaultPrevented).toBe(false);
    expect(win.__hdEarlyInput!.presses).toHaveLength(0);
  });

  it("is dropped, and says so, when the page's code never takes the button", () => {
    open();
    get("pay").click();
    const state = win.__hdEarlyInput!;
    const at = state.presses[0]!.at;
    expect(replayEarlyInput(state, at + 10)).toBe(true);
    expect(replayEarlyInput(state, at + GIVE_UP_MS + 1)).toBe(false);
    expect(get("pay").hasAttribute("data-early-press")).toBe(false);
    expect(acts).toEqual([]);
  });

  it("a second press just before the held one acts does not make it act twice", async () => {
    open();
    get("pay").click();
    await act(async () => {
      root = hydrateRoot(host!, <Desk />);
    });
    expect(isOwned(get("pay"))).toBe(true); // React would act on a press now
    await act(async () => get("pay").click());
    stop = startEarlyInputReplay(win);
    await act(async () => get("pay").click());
    await act(async () => get("card").click()); // a later choice waits its turn too
    await act(async () => get("save").click());
    for (let i = 0; i < 6; i += 1)
      await act(async () => {
        await new Promise((r) => setTimeout(r, 110));
      });
    expect(acts).toEqual(["paid cash false", "sent card"]);
  });

  // DL-5936: a button that removes, cancels or pays with no question in between never acts by itself.
  it.each([
    ["remove", "remove"],
    ["cancel", "cancel"],
    ["charge", "charge"],
    ["spend", "spent"],
  ])("%s, which acts with no question, is not kept", async (name, done) => {
    open();
    get(name).click();
    expect(host!.querySelector("[data-early-press]")).toBeNull();
    await start();
    expect(acts).toEqual([]);
    await act(async () => get(name).click());
    expect(acts).toEqual([done]);
  });

  it("such a button is not kept behind another press, which still acts", async () => {
    open();
    get("pay").click();
    get("remove").click();
    await start();
    expect(acts).toEqual(["paid cash false"]);
  });

  it("such a button does not act ahead of a press that still waits", async () => {
    open();
    get("pay").click();
    // React has the page, the held press has not been passed on yet.
    await act(async () => {
      root = hydrateRoot(host!, <Desk />);
    });
    await act(async () => get("remove").click());
    expect(acts).toEqual([]);
    expect(win.__hdEarlyInput!.presses).toHaveLength(1);
  });

  it("does nothing to a press once the page is ready", async () => {
    open();
    await start();
    await act(async () => get("pay").click());
    await act(async () => get("pay").click());
    expect(acts).toEqual(["paid cash false", "paid cash false"]);
  });
});

// A slow device, for real: React works through this form in many small turns, so a test can act
// while it is half way (DL-5503). React runs on the whole document here, as it does in the app: the
// order in which the keeper and React hear an event depends on it.
describe("while React is half way through the form", () => {
  let slow = false;
  let redraws = false;
  let log: string[] = [];
  let listeners: Parameters<typeof document.addEventListener>[] = [];

  /** Keeps the processor busy, like a big form on a slow phone. */
  const work = (ms: number) => {
    const until = performance.now() + ms;
    while (performance.now() < until);
  };
  function Slow() {
    if (slow) work(6);
    return <i />;
  }
  function SlowForm() {
    const [name, setName] = useState("");
    const [kind, setKind] = useState("");
    // A value the browser knows and the server did not: React redraws the form as it finishes.
    useSyncExternalStore(
      () => () => {},
      () => (redraws ? "browser" : "server"),
      () => "server",
    );
    return (
      <form
        onSubmit={(e) => {
          e.preventDefault();
          log.push(`sent ${name}`);
        }}
      >
        <input aria-label="name" value={name} onChange={(e) => setName(e.target.value)} />
        <select
          aria-label="kind"
          value={kind}
          onChange={(e) => {
            log.push(`list ${e.target.value}`);
            setKind(e.target.value);
          }}
        >
          <option value="">{"None"}</option>
          <option value="b">{"B"}</option>
        </select>
        <input
          aria-label="file"
          type="file"
          onChange={(e) => log.push(`file ${e.target.files?.length}`)}
        />
        <input
          aria-label="date"
          type="date"
          value="2026-12-01"
          onChange={(e) => log.push(`date ${e.target.value}`)}
        />
        {Array.from({ length: 40 }, (_, i) => (
          <Slow key={i} />
        ))}
        <button
          type="button"
          aria-label="act"
          onPointerDown={() => log.push(`pointerdown ${name}`)}
          onKeyDown={() => log.push(`keydown ${name}`)}
          onClick={() => log.push(`click ${name}`)}
        />
        <button type="submit">{"Save"}</button>
      </form>
    );
  }
  const page = (
    <html lang="en">
      {/* eslint-disable-next-line @next/next/no-head-element -- a plain test page, not a screen */}
      <head />
      <body>
        <Suspense fallback={null}>
          <SlowForm />
        </Suspense>
      </body>
    </html>
  );
  const turn = () =>
    new Promise<void>((done) => {
      const c = new MessageChannel();
      c.port1.onmessage = () => {
        c.port1.close();
        done();
      };
      c.port2.postMessage(0);
    });
  /**
   * Waits until React has finished the form, however busy the computer is, and then long enough for
   * anything kept to be given once, or wrongly twice.
   */
  const settle = async () => {
    const started = performance.now();
    while (!isOwned(get("name")) && performance.now() - started < 8000) await wait(10);
    await wait(400);
  };
  const get = <T extends Element>(label: string) =>
    document.querySelector(`[aria-label="${label}"]`) as unknown as T;
  const button = () => document.querySelector<HTMLElement>("button[type=submit]")!;
  const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));

  /** React marks a document it listens on; a mark left by another test would keep it from listening. */
  const forgetReact = () => {
    const marks = document as unknown as Record<string, unknown>;
    for (const k of Object.keys(marks)) if (k.startsWith("_reactListening")) delete marks[k];
  };

  /** Opens the page, does `early`, starts React and the keeper, and stops when React is half way. */
  async function openHalfWay(early: () => void = () => {}) {
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = false;
    forgetReact();
    slow = false;
    log = [];
    listeners = [];
    document.documentElement.innerHTML = renderToString(page).replace(
      /^<html[^>]*>|<\/html>$/g,
      "",
    );
    delete win.__hdEarlyInput;
    // Notes every listener, the script's first and then React's, so the next test starts clean.
    const add = document.addEventListener.bind(document);
    document.addEventListener = ((...a: Parameters<typeof add>) => {
      listeners.push(a);
      add(...a);
    }) as typeof add;
    new Function(EARLY_INPUT_SCRIPT)();
    early();
    slow = true;
    root = hydrateRoot(document, page);
    document.addEventListener = add;
    stop = startEarlyInputReplay(win);
    const box = get<HTMLInputElement>("name");
    // The date box is the last one before the slow part: once it is marked, so are the others.
    const last = get<HTMLInputElement>("date");
    const marked = () => Object.keys(last).some((k) => k.startsWith("__reactFiber$"));
    for (let i = 0; i < 20_000 && !marked(); i += 1) await turn();
    expect(marked()).toBe(true);
    expect(isOwned(box)).toBe(false);
  }

  afterEach(() => {
    for (const a of listeners) document.removeEventListener(a[0], a[1], a[2]);
    root?.unmount();
    root = null;
    redraws = false;
    forgetReact();
    document.documentElement.innerHTML = "<head></head><body></body>";
    (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  });

  const pickNow = (el: HTMLInputElement, text: string) => {
    // As a person or the browser does it: React's own watcher is not told.
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!.call(el, text);
    el.dispatchEvent(new Event("input", { bubbles: true }));
  };
  const holdTheForm = () => {
    typeEarly(get("name"), "Asha");
    const send = new Event("submit", { bubbles: true, cancelable: true });
    document.querySelector("form")!.dispatchEvent(send);
  };
  const pointer = (type: string, on: Element, button = 0) =>
    on.dispatchEvent(Object.assign(new Event(type, { bubbles: true }), { button }));

  it.each([false, true])("text filled in now is kept (the form redraws: %s)", async (redraw) => {
    redraws = redraw;
    await openHalfWay();
    pickNow(get("name"), "Asha");
    await settle();
    expect(get<HTMLInputElement>("name").value).toBe("Asha");
    button().click();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a list changed now is kept when the form redraws", async () => {
    redraws = true;
    await openHalfWay();
    const list = get<HTMLSelectElement>("kind");
    list.value = "b";
    list.dispatchEvent(new Event("input", { bubbles: true }));
    list.dispatchEvent(new Event("change", { bubbles: true }));
    await settle();
    expect(log).toEqual(["list b"]);
    expect(list.value).toBe("b");
  });

  it("a press that began before the page's code sends a held form once", async () => {
    await openHalfWay(() => {
      holdTheForm();
      pointer("pointerdown", button());
    });
    await wait(700); // the finger is still down
    pointer("pointerup", button());
    button().click();
    await settle();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a tap elsewhere just before a slow press on Save sends a held form once", async () => {
    await openHalfWay(holdTheForm);
    pointer("pointerdown", document.body);
    pointer("pointerup", document.body);
    await wait(20);
    pointer("pointerdown", button());
    await wait(350);
    pointer("pointerup", button());
    button().click();
    await settle();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a right click, or a press whose end never arrives, does not hold a form back", async () => {
    await openHalfWay(holdTheForm);
    pointer("pointerdown", document.body, 2);
    await settle();
    expect(log).toEqual(["sent Asha"]);
    log = [];
    win.__hdEarlyInput!.forms.push({ form: document.forms[0]!, by: null, at: Date.now() });
    pointer("pointerdown", document.body);
    win.__hdEarlyInput!.down -= 6_000;
    win.__hdEarlyInput!.kick!();
    await settle();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a list changed now is reported once", async () => {
    await openHalfWay();
    const list = get<HTMLSelectElement>("kind");
    list.value = "b";
    list.dispatchEvent(new Event("input", { bubbles: true }));
    list.dispatchEvent(new Event("change", { bubbles: true }));
    await settle();
    expect(log).toEqual(["list b"]);
    expect(list.value).toBe("b");
  });

  it("a file picked now is reported once", async () => {
    await openHalfWay();
    const file = get<HTMLInputElement>("file");
    Object.defineProperty(file, "files", { value: [new File(["x"], "a.csv")] });
    file.dispatchEvent(new Event("input", { bubbles: true }));
    file.dispatchEvent(new Event("change", { bubbles: true }));
    await settle();
    expect(log).toEqual(["file 1"]);
  });

  it("a date filled in now (one event, as dictation and some pickers send), shown only later, is reported once", async () => {
    await openHalfWay();
    const date = get<HTMLInputElement>("date");
    pickNow(date, "2026-12-09");
    await settle();
    expect(log).toEqual(["date 2026-12-09"]);
  });

  it.each(["pointerdown", "keydown", "click"])(
    "a button that acts on %s sees all the typed text",
    async (type) => {
      await openHalfWay(() => {
        typeEarly(get("name"), "As");
        typeEarly(get("name"), "Asha");
      });
      get("act").dispatchEvent(new Event(type, { bubbles: true }));
      await settle();
      expect(log).toEqual([`${type} Asha`]);
    },
  );

  it("a single click, with nothing before it, saves the typed text", async () => {
    await openHalfWay(() => typeEarly(get("name"), "Asha"));
    button().click();
    await settle();
    expect(log).toEqual(["sent Asha"]);
    expect(get<HTMLInputElement>("name").value).toBe("Asha");
  });

  it("a form sent with no press at all saves the typed text", async () => {
    await openHalfWay(() => typeEarly(get("name"), "Asha"));
    document.querySelector("form")!.requestSubmit();
    await settle();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a redraw before the text is handed over does not lose it", async () => {
    await openHalfWay(() => typeEarly(get("name"), "Asha"));
    // Making a list choice finishes the form and redraws it, which empties the other boxes.
    const list = get<HTMLSelectElement>("kind");
    list.value = "b";
    list.dispatchEvent(new Event("change", { bubbles: true }));
    expect(get<HTMLInputElement>("name").value).toBe("");
    await settle();
    expect(get<HTMLInputElement>("name").value).toBe("Asha");
    button().click();
    expect(log).toEqual(["list b", "sent Asha"]);
  });

  it("a form sent just after React finished, before the next look, saves the typed text", async () => {
    await openHalfWay(() => typeEarly(get("name"), "Asha"));
    get("date").dispatchEvent(new Event("input", { bubbles: true })); // React finishes here
    expect(isOwned(get("name"))).toBe(true);
    document.querySelector("form")!.requestSubmit();
    await settle();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a form sent early and pressed again is sent once", async () => {
    await openHalfWay(() => {
      typeEarly(get("name"), "Asha");
      const send = new Event("submit", { bubbles: true, cancelable: true });
      document.querySelector("form")!.dispatchEvent(send);
    });
    button().click();
    await settle();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a held form and a slow press on Save send it once", async () => {
    await openHalfWay(() => {
      typeEarly(get("name"), "Asha");
      const send = new Event("submit", { bubbles: true, cancelable: true });
      document.querySelector("form")!.dispatchEvent(send);
    });
    button().dispatchEvent(new Event("pointerdown", { bubbles: true }));
    await wait(350); // the finger is still down
    button().dispatchEvent(new Event("pointerup", { bubbles: true }));
    button().click();
    await settle();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a held form is still sent when the press was on something else", async () => {
    await openHalfWay(() => {
      typeEarly(get("name"), "Asha");
      const send = new Event("submit", { bubbles: true, cancelable: true });
      document.querySelector("form")!.dispatchEvent(send);
    });
    document.body.dispatchEvent(new Event("pointerdown", { bubbles: true }));
    document.body.dispatchEvent(new Event("pointercancel", { bubbles: true }));
    await settle();
    expect(log).toEqual(["sent Asha"]);
  });

  it("a button pressed half way acts once", async () => {
    await openHalfWay(() => get<HTMLElement>("act").click());
    get<HTMLElement>("act").click();
    get<HTMLElement>("act").click();
    await settle();
    expect(log).toEqual(["click "]);
  });

  it("text typed long before the page's code arrived is kept", async () => {
    await openHalfWay(() => {
      typeEarly(get("name"), "Asha");
      win.__hdEarlyInput!.touched[0]!.at -= GIVE_UP_MS + 1000;
    });
    await settle();
    button().click();
    expect(log).toEqual(["sent Asha"]);
  });
});

it("React still marks unfinished parts the way isOwned reads them", () => {
  // Both copies of React the app can run: its own and the one inside Next. If this fails after an
  // update, look up getNearestMountedFiber there and correct UNFINISHED (DL-5503).
  const at = createRequire(import.meta.url).resolve;
  const own = at("react-dom/package.json").replace("package.json", "cjs/");
  const inNext = at("next/package.json").replace("package.json", "dist/compiled/react-dom/cjs/");
  for (const dir of [own, inNext])
    expect(readFileSync(`${dir}react-dom-client.production.js`, "utf8")).toMatch(/flags & 4098/);
});

// DL-5505: a switch pressed before React takes it over must turn, once.
describe("a switch pressed before the page is ready", () => {
  function Switches({ onSend }: { onSend: (on: boolean) => void }) {
    const [on, setOn] = useState(false);
    const [plain, setPlain] = useState(0);
    return (
      <form
        onSubmit={(e) => {
          e.preventDefault();
          onSend(on);
        }}
      >
        <button type="button" role="switch" aria-checked={on} onClick={() => setOn(!on)}>
          <span>{on ? "On" : "Off"}</span>
        </button>
        <button type="button" aria-label="plain" onClick={() => setPlain(plain + 1)}>
          {plain}
        </button>
      </form>
    );
  }
  const sent: boolean[] = [];
  const send = (on: boolean) => sent.push(on);

  function open() {
    sent.length = 0;
    host = document.createElement("div");
    host.innerHTML = renderToString(<Switches onSend={send} />);
    document.body.appendChild(host);
    runScript();
    return {
      sw: host.querySelector<HTMLButtonElement>('[role="switch"]')!,
      word: host.querySelector<HTMLSpanElement>('[role="switch"] span')!,
      plain: host.querySelector<HTMLButtonElement>('[aria-label="plain"]')!,
      form: host.querySelector("form")!,
    };
  }
  const turns = async (n = 5) => {
    for (let i = 0; i < n; i += 1) {
      await act(async () => {
        await new Promise((r) => setTimeout(r, 120));
      });
    }
  };
  async function live(withReplay = true) {
    await act(async () => {
      root = hydrateRoot(host!, <Switches onSend={send} />);
    });
    if (withReplay) stop = startEarlyInputReplay(win);
    await turns();
  }

  it("turns once the page is ready, also when the finger is on the word inside it", async () => {
    const p = open();
    p.word.click();
    expect(p.sw.getAttribute("aria-checked")).toBe("false");
    await live();
    expect(p.sw.getAttribute("aria-checked")).toBe("true");
    expect(win.__hdEarlyInput!.presses).toHaveLength(0);
  });

  it("stays off without the keeper (the bug this fixes)", async () => {
    const p = open();
    p.sw.click();
    await live(false);
    expect(p.sw.getAttribute("aria-checked")).toBe("false");
  });

  it("turns once when it was pressed twice, because nothing moved after the first press", async () => {
    const p = open();
    p.sw.click();
    p.sw.click();
    await live();
    expect(p.sw.getAttribute("aria-checked")).toBe("true");
  });

  it("is not turned back when React reported the press itself", async () => {
    const p = open();
    await live();
    await act(async () => p.sw.click());
    await turns(2);
    expect(p.sw.getAttribute("aria-checked")).toBe("true");
  });

  it("pressed again before the early press was handed over, turns once", async () => {
    const p = open();
    p.sw.click();
    await act(async () => {
      root = hydrateRoot(host!, <Switches onSend={send} />);
    });
    stop = startEarlyInputReplay(win);
    await act(async () => {
      p.sw.dispatchEvent(new Event("pointerdown", { bubbles: true }));
      p.sw.click();
    });
    await turns();
    expect(p.sw.getAttribute("aria-checked")).toBe("true");
  });

  it("turns before the form it is in is sent", async () => {
    const p = open();
    p.sw.click();
    p.form.requestSubmit();
    await live();
    expect(sent).toEqual([true]);
  });

  // DL-5505 kept switches only; since DL-5900 every button keeps its press.
  it("another button beside it acts once too", async () => {
    const p = open();
    p.plain.click();
    p.plain.click();
    await live();
    expect(p.plain.textContent).toBe("1");
    expect(p.sw.getAttribute("aria-checked")).toBe("false");
  });

  it("a switch that left the page, or that React never takes over, is let go", () => {
    const p = open();
    p.sw.click();
    const state = win.__hdEarlyInput!;
    expect(replayEarlyInput(state, Date.now())).toBe(true);
    expect(replayEarlyInput(state, Date.now() + GIVE_UP_MS + 1)).toBe(false);
    p.sw.click();
    p.sw.remove();
    expect(replayEarlyInput(state, Date.now())).toBe(false);
  });

  it("a press while React has the page half done is not handed over a second time", async () => {
    // React finishes the part at once for the press and reports it itself.
    let release!: () => void;
    let waiting = true;
    const gate = new Promise<void>((r) => (release = r)).then(() => (waiting = false));
    const Late = () => {
      if (waiting) throw gate;
      return null;
    };
    const page = (late: boolean) => (
      <Suspense fallback={null}>
        <Switches onSend={send} />
        {late ? <Late /> : null}
      </Suspense>
    );
    host = document.createElement("div");
    host.innerHTML = renderToString(page(false));
    document.body.appendChild(host);
    runScript();
    const sw = host.querySelector<HTMLButtonElement>('[role="switch"]')!;
    await act(async () => {
      root = hydrateRoot(host!, page(true));
    });
    stop = startEarlyInputReplay(win);
    await act(async () => sw.click());
    release();
    await turns(8);
    expect(sw.isConnected ? sw.getAttribute("aria-checked") : "gone").toBe("true");
  });
});
