/**
 * Keeps what a person types, picks or submits while a page is still starting up (DL-3000).
 *
 * A full page load shows the server's HTML first; React takes over each box a moment later
 * ("hydration"). Anything typed in that gap stays visible in the box, but the screen never hears
 * about it: React adopts the box's current text as already known, so the form's own state stays
 * empty. The save then sends nothing ("enter your username") or the next refresh wipes the box.
 * A form submitted with Enter in that gap is sent by the browser itself, as a plain address with
 * every box in it (passwords included).
 *
 * Two parts, both in the root layout so every screen is covered:
 * 1. EARLY_INPUT_SCRIPT, a tiny inline script that runs before any app code. It notes every box,
 *    list or file picker changed before React owns it, and holds back a form sent before React
 *    owns it.
 * 2. replayEarlyInput (run by EarlyInputKeeper once React is live) waits until React owns each
 *    noted box, then tells React about the change as if it had just been typed, and sends the
 *    held form through React's own submit handler.
 *
 * Nothing runs unless something was changed early, so normal page loads cost nothing.
 */

/** React's own mark on a DOM node it has taken over. */
const OWNED_PREFIX = "__reactFiber$";

/**
 * React marks the boxes one by one while it takes over a part of the page, and finishes the whole
 * part at once later. Until then an event it is told about is lost, and a redraw empties the boxes
 * it has not reached. These are its own marks for "not finished yet" (Placement and Hydrating, the
 * same two its getNearestMountedFiber checks; DL-5503).
 */
const UNFINISHED = 4098;

type Fiber = { flags: number; alternate: Fiber | null; return: Fiber | null };

/** State shared between the inline script and the replayer (window.__hdEarlyInput). */
export type EarlyInputState = {
  touched: { el: Element; at: number }[];
  forms: { form: HTMLFormElement; by: Element | null; at: number }[];
  kick: (() => void) | null;
};

/**
 * The inline script. Plain ES5, no imports: it runs as soon as the browser reads <body>, long
 * before the app's own code arrives. Keep it in step with isOwned below.
 */
export const EARLY_INPUT_SCRIPT = `(function(){
var w=window;if(w.__hdEarlyInput)return;
var s=w.__hdEarlyInput={touched:[],forms:[],kick:null};
function owned(n){var k=Object.keys(n),f=null,i;for(i=0;i<k.length;i++)if(k[i].indexOf("${OWNED_PREFIX}")===0)f=n[k[i]];
if(!f)return false;for(;f&&!f.alternate;f=f.return)if(f.flags&${UNFINISHED})return false;return true;}
function field(t){return !!t&&(t.tagName==="INPUT"||t.tagName==="TEXTAREA"||t.tagName==="SELECT");}
function seen(list,key,v){for(var i=0;i<list.length;i++)if(list[i][key]===v)return true;return false;}
function note(e){var t=e.target;if(!field(t)||owned(t))return;if(!seen(s.touched,"el",t))s.touched.push({el:t,at:Date.now()});if(s.kick)s.kick();}
document.addEventListener("input",note,true);
document.addEventListener("change",note,true);
document.addEventListener("submit",function(e){var f=e.target;if(!f||f.tagName!=="FORM"||owned(f))return;
var a=f.getAttribute("action");if(a&&a.trim().toLowerCase().indexOf("javascript:")!==0)return;
e.preventDefault();if(!seen(s.forms,"form",f))s.forms.push({form:f,by:e.submitter||null,at:Date.now()});if(s.kick)s.kick();},true);
})();`;

/** True once React has finished taking over the part of the page this DOM node is in. */
export function isOwned(node: Element): boolean {
  const key = Object.keys(node).find((k) => k.startsWith(OWNED_PREFIX));
  let fiber = key ? (node as unknown as Record<string, Fiber | null>)[key] : null;
  if (!fiber) return false;
  for (; fiber && !fiber.alternate; fiber = fiber.return) {
    if (fiber.flags & UNFINISHED) return false;
  }
  return true;
}

/** How long to wait for React to take over a noted box before letting it go. */
export const GIVE_UP_MS = 30_000;

function nativeValueSetter(el: HTMLInputElement | HTMLTextAreaElement) {
  const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement : HTMLInputElement;
  return Object.getOwnPropertyDescriptor(proto.prototype, "value")?.set;
}

/** What a box held when it was picked up for replay (React may redraw it meanwhile). */
type Snapshot = { typed: string | null; chosen: boolean[] | null };

function snapshot(el: Element): Snapshot {
  if (el instanceof HTMLSelectElement) {
    return { typed: null, chosen: Array.from(el.options, (o) => o.selected) };
  }
  if (el instanceof HTMLTextAreaElement) return { typed: el.value, chosen: null };
  if (el instanceof HTMLInputElement && el.type !== "file")
    return { typed: el.value, chosen: null };
  return { typed: null, chosen: null };
}

/** Tells React about a change it missed, as if it had just happened. */
function replayField(el: Element, { typed, chosen }: Snapshot): void {
  if (el instanceof HTMLSelectElement) {
    if (chosen) Array.from(el.options).forEach((o, i) => (o.selected = chosen[i] ?? false));
    el.dispatchEvent(new Event("change", { bubbles: true }));
    return;
  }
  if (el instanceof HTMLInputElement && el.type === "file") {
    if (el.files && el.files.length > 0) el.dispatchEvent(new Event("change", { bubbles: true }));
    return;
  }
  if (typed === null || !(el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement)) {
    return;
  }
  // React keeps defaultValue equal to what it last rendered. Equal means React already knows
  // this text (for example the person kept typing after the page was ready): nothing to do.
  if (typed === el.defaultValue) return;
  const set = nativeValueSetter(el);
  if (!set) return;
  const focused = el.ownerDocument.activeElement === el;
  let start: number | null = null;
  let end: number | null = null;
  try {
    start = el.selectionStart;
    end = el.selectionEnd;
  } catch {
    // Some box kinds (email, number) have no caret position.
  }
  // React only reports a change when the text differs from the last text it saw. Show it the
  // rendered text first (through its own watcher), then put the typed text back underneath it.
  el.value = el.defaultValue;
  set.call(el, typed);
  el.dispatchEvent(new Event("input", { bubbles: true }));
  if (focused && start !== null && end !== null) {
    try {
      el.setSelectionRange(start, end);
    } catch {
      // as above
    }
  }
}

/**
 * Replays whatever React now owns. Returns true while something is still waiting for React,
 * so the caller knows to look again shortly.
 */
export function replayEarlyInput(state: EarlyInputState, now: number = Date.now()): boolean {
  const waiting: EarlyInputState["touched"] = [];
  const ready: { el: Element; snap: Snapshot }[] = [];
  for (const item of state.touched) {
    const { el } = item;
    if (!el.isConnected) continue; // replaced or removed: nothing left to keep
    if (!isOwned(el)) {
      if (now - item.at < GIVE_UP_MS) waiting.push(item);
      continue;
    }
    ready.push({ el, snap: snapshot(el) });
  }
  // Read every box first: React may redraw the form after the first replay, which would put the
  // other boxes back to the empty text it still believes in.
  for (const { el, snap } of ready) replayField(el, snap);
  const replayed = ready.length > 0;
  state.touched = waiting;

  const forms: EarlyInputState["forms"] = [];
  for (const item of state.forms) {
    const { form, by } = item;
    if (!form.isConnected) continue;
    // React applies the replayed text on its next turn, not at once: a form whose boxes were
    // replayed in this pass is sent on the next pass, so its submit handler sees the new text.
    const fieldsPending = replayed || waiting.some((w) => form.contains(w.el));
    if (!isOwned(form) || fieldsPending) {
      if (now - item.at < GIVE_UP_MS) forms.push(item);
      continue;
    }
    const submitter =
      by && by.isConnected && (by as HTMLButtonElement).form === form
        ? (by as HTMLButtonElement)
        : undefined;
    form.requestSubmit(submitter);
  }
  state.forms = forms;
  return state.touched.length > 0 || state.forms.length > 0;
}

/**
 * Starts replaying for this page: once now, then again whenever the inline script notes
 * something React does not own yet, and every short while until everything noted is handled.
 * Returns a stop function.
 */
export function startEarlyInputReplay(win: Window & { __hdEarlyInput?: EarlyInputState }) {
  const state = win.__hdEarlyInput;
  if (!state) return () => {};
  let timer: number | null = null;
  const run = () => {
    timer = null;
    if (replayEarlyInput(state)) schedule(100);
  };
  const schedule = (ms: number) => {
    if (timer === null) timer = win.setTimeout(run, ms);
  };
  state.kick = () => schedule(0);
  // A press or key in the moment between React taking over the boxes and the next look must find
  // the typed text already handed over; otherwise the button acts on empty boxes and its redraw
  // wipes what the person typed (DL-5503). First in line on the window, so it runs before React.
  const handOverNow = () => {
    if (state.touched.length > 0) replayEarlyInput(state);
  };
  const PRESSES = ["pointerdown", "keydown", "click"] as const;
  for (const type of PRESSES) win.addEventListener(type, handOverNow, true);
  // Let React finish the change it is handling, then look.
  schedule(0);
  return () => {
    state.kick = null;
    for (const type of PRESSES) win.removeEventListener(type, handOverNow, true);
    if (timer !== null) win.clearTimeout(timer);
    timer = null;
  };
}
