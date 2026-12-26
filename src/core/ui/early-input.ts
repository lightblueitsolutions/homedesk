/**
 * Keeps what a person types, picks or submits while a page is still starting up (DL-3000).
 *
 * A full page load shows the server's HTML first; React takes over each box a moment later
 * ("hydration"). Anything typed in that gap stays visible in the box, but the screen never hears
 * about it: React adopts the box's current text as already known, so the form's own state stays
 * empty. The save then sends nothing ("enter your username") or the next refresh wipes the box.
 * A form submitted with Enter in that gap is sent by the browser itself, as a plain address with
 * every box in it (passwords included).
 * A button pressed in that gap does nothing at all, and says nothing (DL-5900).
 *
 * Two parts, both in the root layout so every screen is covered:
 * 1. EARLY_INPUT_SCRIPT, a tiny inline script that runs before any app code. It notes every box,
 *    list or file picker changed before React owns it, and holds back a form sent, or a button
 *    pressed, before React owns it.
 * 2. replayEarlyInput (run by EarlyInputKeeper once React is live) waits until React owns each
 *    noted box, then tells React about the change as if it had just been typed, presses the held
 *    buttons in their order, and sends the held form through React's own submit handler.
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

/** The text of a box, which options of a list are chosen, or null for a file picker. */
type Held = string | boolean[] | null;

/** `held`: what the box holds, kept because a redraw may empty it before React hears of it. */
type Touched = { el: Element; at: number; held: Held };

/** State shared between the inline script and the replayer (window.__hdEarlyInput). */
export type EarlyInputState = {
  /** Boxes changed since the last held press. */
  touched: Touched[];
  forms: { form: HTMLFormElement; by: Element | null; at: number }[];
  /**
   * Buttons pressed early, each once, in the order they were pressed (DL-5900). `before`: the boxes
   * changed before this press and after the one ahead of it, so that a button that fills or clears
   * a box never undoes what was typed after it.
   */
  presses: { el: HTMLElement; at: number; before: Touched[] }[];
  /** True while something held is being passed on, so that it is not noted or held again. */
  passing: boolean;
  /** When the finger or mouse button went down, or 0: a press may be about to send a form. */
  down: number;
  kick: (() => void) | null;
};

/**
 * What a press can land on, nearest first. Only a button and a table row that opens something are
 * held; the rest is in the list so that a link or a box inside such a row keeps its own press.
 */
const PRESSABLE = "button,tr.hd-table__row--click,a[href],input,select,textarea,label,summary";

/**
 * The inline script. Plain ES5, no imports: it runs as soon as the browser reads <body>, long
 * before the app's own code arrives. Keep it in step with isOwned below.
 *
 * It also forgets a note once React reports that change itself. React finishes a part of the page
 * there and then when an event for it arrives, so a change made half way is noted on the way in
 * (note) and may be reported by React on the way out, right after `told`. React always reports
 * a list or file; a redraw in between may have put the old choice back, so `told` first puts the
 * person's own back. React reports text only when it differs from the last text it saw (its
 * _valueTracker); otherwise the note stays and is handed over as usual.
 *
 * A held form that is sent again is dropped, so it is sent once.
 *
 * A held press never reaches React, not even when React is half way and could act on it, so the
 * one time it is passed on later is the only time it acts: a money button never acts twice. While
 * one is held, presses and forms that follow wait behind it, so everything happens in the order the
 * person did it. The same button pressed again counts once; when only text was typed in between, its
 * one press comes after that text. A button that removes, cancels or pays with no question in between
 * (data-acts-at-once, DL-5936) is never held: its press does nothing, as before, and has to be made
 * again when the page is ready. The same goes for a form with that mark. A button shows data-early-press while its press is held. Links are the browser's
 * own work and are left alone, and so are the send buttons of a form (the form itself is held).
 */
export const EARLY_INPUT_SCRIPT = `(function(){
var w=window;if(w.__hdEarlyInput)return;
var s=w.__hdEarlyInput={touched:[],forms:[],presses:[],passing:false,down:0,kick:null},up=0;
function owned(n){var k=Object.keys(n),f=null,i;for(i=0;i<k.length;i++)if(k[i].indexOf("${OWNED_PREFIX}")===0)f=n[k[i]];
if(!f)return false;for(;f&&!f.alternate;f=f.return)if(f.flags&${UNFINISHED})return false;return true;}
function field(t){return !!t&&(t.tagName==="INPUT"||t.tagName==="TEXTAREA"||t.tagName==="SELECT");}
function seen(list,key,v){for(var i=0;i<list.length;i++)if(list[i][key]===v)return true;return false;}
function drop(list,key,v){for(var i=list.length-1;i>=0;i--)if(list[i][key]===v)list.splice(i,1);}
function held(t){if(t.tagName==="SELECT")return [].map.call(t.options,function(o){return o.selected;});return t.type==="file"?null:t.value;}
function note(e){var t=e.target,i;if(s.passing||!field(t))return;for(i=0;i<s.touched.length;i++)if(s.touched[i].el===t)s.touched[i].held=held(t);
if(owned(t)&&!s.presses.length)return;if(!seen(s.touched,"el",t))s.touched.push({el:t,at:Date.now(),held:held(t)});if(s.kick)s.kick();}
document.addEventListener("input",note,true);
document.addEventListener("change",note,true);
function told(e){var t=e.target,i,h,list,k;if(s.passing||s.presses.length||!field(t)||!owned(t))return;for(i=0;i<s.touched.length&&s.touched[i].el!==t;i++);
if(i===s.touched.length)return;h=s.touched[i].held;list=t.tagName==="SELECT";
if(list)for(k=0;k<t.options.length;k++)t.options[k].selected=!!h[k];
k=t._valueTracker;if(list||h===null?e.type==="change":k&&k.getValue()!==t.value)drop(s.touched,"el",t);}
document.addEventListener("input",told);
document.addEventListener("change",told);
document.addEventListener("submit",function(e){var f=e.target;if(!f||f.tagName!=="FORM")return;var mine=owned(f);if(mine&&!s.presses.length)return drop(s.forms,"form",f);
var a=f.getAttribute("action");if(a&&a.trim().toLowerCase().indexOf("javascript:")!==0)return;
e.preventDefault();if(mine)e.stopImmediatePropagation();if(f.hasAttribute("data-acts-at-once"))return;if(!seen(s.forms,"form",f))s.forms.push({form:f,by:e.submitter||null,at:Date.now()});if(s.kick)s.kick();},true);
document.addEventListener("click",function(e){if(s.passing||!e.target||!e.target.closest)return;
var b=e.target.closest("${PRESSABLE}");if(!b||b.tagName!=="BUTTON"&&b.tagName!=="TR")return;
if(b.form&&b.type!=="button")return;if(!s.presses.length&&owned(b))return;
e.preventDefault();e.stopImmediatePropagation();if(b.hasAttribute("data-acts-at-once"))return;
var l=s.presses[s.presses.length-1],i;
if(!seen(s.presses,"el",b)){s.presses.push({el:b,at:Date.now(),before:s.touched});s.touched=[];b.setAttribute("data-early-press","");}
else if(l.el===b){for(i=0;i<s.touched.length;i++){drop(l.before,"el",s.touched[i].el);l.before.push(s.touched[i]);}s.touched=[];}
if(s.kick)s.kick();},true);
function lift(){clearTimeout(up);up=setTimeout(function(){s.down=0;},50);}
w.addEventListener("pointerdown",function(e){if(e.button)return;clearTimeout(up);s.down=Date.now();},true);
w.addEventListener("pointerup",lift,true);
w.addEventListener("pointercancel",lift,true);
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

/**
 * How long a finger or button that is down may hold a form back. The end of a press can go missing
 * (a system menu opens, the window loses focus); the form must still be sent.
 */
const LONGEST_PRESS_MS = 5_000;

/** How long to wait for React to take over a noted box before letting it go. */
export const GIVE_UP_MS = 30_000;

function nativeValueSetter(el: HTMLInputElement | HTMLTextAreaElement) {
  const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement : HTMLInputElement;
  return Object.getOwnPropertyDescriptor(proto.prototype, "value")?.set;
}

/** Tells React about a change it missed, as if it had just happened. */
function replayField({ el, held }: EarlyInputState["touched"][number]): void {
  if (el instanceof HTMLSelectElement) {
    if (Array.isArray(held))
      Array.from(el.options).forEach((o, i) => (o.selected = held[i] ?? false));
    el.dispatchEvent(new Event("change", { bubbles: true }));
    return;
  }
  if (el instanceof HTMLInputElement && el.type === "file") {
    if (el.files && el.files.length > 0) el.dispatchEvent(new Event("change", { bubbles: true }));
    return;
  }
  if (
    typeof held !== "string" ||
    !(el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement)
  ) {
    return;
  }
  // React keeps defaultValue equal to what it last rendered. Equal means React already knows
  // this text (for example the person kept typing after the page was ready): nothing to do.
  if (held === el.defaultValue) return;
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
  set.call(el, held);
  el.dispatchEvent(new Event("input", { bubbles: true }));
  if (focused && start !== null && end !== null) {
    try {
      el.setSelectionRange(start, end);
    } catch {
      // as above
    }
  }
}

/** Replays the boxes React now owns, and gives back the rest. */
function replayFields(
  state: EarlyInputState,
  list: Touched[],
  now: number,
): { waiting: Touched[]; replayed: boolean } {
  const waiting: Touched[] = [];
  const ready: Touched[] = [];
  for (const item of list) {
    const { el } = item;
    if (!el.isConnected) continue; // replaced or removed: nothing left to keep
    if (!isOwned(el)) {
      if (now - item.at < GIVE_UP_MS) waiting.push(item);
      continue;
    }
    ready.push(item);
  }
  // React may redraw the form at any moment, also after the first replay, which puts the other
  // boxes back to the empty text it still believes in. So what was typed is read from the note.
  state.passing = true;
  try {
    for (const item of ready) replayField(item);
  } finally {
    state.passing = false;
  }
  return { waiting, replayed: ready.length > 0 };
}

/** A window that asks something first (a dialog) lies over the page: what is under it can't be pressed. */
function behindDialog(el: Element): boolean {
  const open = Array.from(el.ownerDocument.querySelectorAll('[aria-modal="true"]'));
  return open.length > 0 && !open.some((d) => d.contains(el));
}

function letGo(presses: EarlyInputState["presses"]): void {
  for (const { el } of presses) el.removeAttribute("data-early-press");
}

/**
 * Passes on the first held press, at most one each time, so that React has redrawn before the next
 * one. If its button is no longer there, is switched off, or lies behind a window that has opened,
 * then what the person saw has changed: that press and everything after it, held forms included, is
 * let go rather than guessed. The buttons look normal again and can be pressed.
 */
function replayPress(state: EarlyInputState, now: number): void {
  const [first] = state.presses;
  if (!first) return;
  const { el, at } = first;
  const waiting = el.isConnected && !isOwned(el);
  if (waiting && now - at < GIVE_UP_MS) return;
  if (waiting || !el.isConnected || (el as HTMLButtonElement).disabled || behindDialog(el)) {
    letGo(state.presses);
    // What was typed stays, the newest text of each box.
    const newest = new Map<Element, Touched>();
    for (const item of [...state.presses.flatMap((p) => p.before), ...state.touched])
      newest.set(item.el, item);
    state.touched = [...newest.values()];
    state.presses = [];
    state.forms = [];
    return;
  }
  // Off the list before it acts, so nothing that goes wrong while it acts can press it again.
  state.presses = state.presses.slice(1);
  letGo([first]);
  state.passing = true;
  try {
    el.click();
  } finally {
    state.passing = false;
  }
}

/**
 * Replays whatever React now owns. Returns true while something is still waiting for React,
 * so the caller knows to look again shortly.
 */
export function replayEarlyInput(state: EarlyInputState, now: number = Date.now()): boolean {
  const [first] = state.presses;
  const pressed = Boolean(first);
  const { waiting, replayed } = replayFields(state, first ? first.before : state.touched, now);
  // A press waits for the boxes changed before it, and the form for both, each on its own turn (see
  // below). Boxes changed after a press wait for that press.
  if (first) {
    first.before = waiting;
    if (!replayed && waiting.length === 0) replayPress(state, now);
  } else state.touched = waiting;
  const pressing = state.down > 0 && now - state.down < LONGEST_PRESS_MS;
  const forms: EarlyInputState["forms"] = [];
  for (const item of [...state.forms]) {
    const { form, by } = item;
    if (!form.isConnected) continue;
    // React applies the replayed text on its next turn, not at once: a form whose boxes were
    // replayed in this pass is sent on the next pass, so its submit handler sees the new text.
    const fieldsPending = replayed || pressed || state.touched.some((w) => form.contains(w.el));
    // A press under way may be on this form's own button, which sends it: wait for its end.
    if (!isOwned(form) || fieldsPending || pressing) {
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
  return state.touched.length > 0 || state.forms.length > 0 || state.presses.length > 0;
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
  // The wait for React counts from here, not from when the person typed: on a slow connection the
  // page's code can arrive long after.
  const started = Date.now();
  const typed = [...state.touched, ...state.presses.flatMap((p) => p.before)];
  for (const item of [...typed, ...state.forms, ...state.presses]) item.at = started;
  // A press, key or send must find the typed text already handed over; otherwise the button acts on
  // empty boxes and its redraw wipes what the person typed (DL-5503). First in line on the window,
  // so it runs before React. An "input" event makes React finish that part of the page at once, and
  // reports nothing by itself: the text is the same, and lists and files report on "change".
  const handOverNow = () => {
    // While a press is held, everything after it waits its turn.
    if (state.touched.length === 0 || state.presses.length > 0 || state.passing) return;
    for (const { el } of [...state.touched]) {
      if (!isOwned(el)) el.dispatchEvent(new Event("input", { bubbles: true }));
    }
    state.touched = replayFields(state, state.touched, Date.now()).waiting;
  };
  const PRESSES = ["pointerdown", "keydown", "click", "submit"] as const;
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
