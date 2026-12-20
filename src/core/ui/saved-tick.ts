import "./saved-tick.css";

/**
 * The small green tick that appears at the top right of the card (or screen) where something was
 * just saved (Ibrahim, 20 Dec 2026). ActionButton calls it when its "Saved" state starts, so every
 * save button in the product shows it without its own code.
 *
 * - It is a picture only (aria-hidden): the button's own words ("Saving…", "Saved") are what screen
 *   readers hear.
 * - It is drawn on top of the page (fixed, outside the layout), so nothing moves and no screen can
 *   scroll sideways because of it.
 * - With "reduce motion" on, it appears and goes without moving (saved-tick.css).
 */

/** The box the tick sits on: the nearest card, panel, dialog, section or form of the button. */
const SCOPE =
  "[data-save-scope], [role='dialog'], .hd-card, .settings-section, section, form, article";

export function saveScopeOf(el: Element | null): HTMLElement | null {
  if (!el) return null;
  return (el.closest(SCOPE) as HTMLElement | null) ?? null;
}

/** How long the tick stays on screen. */
export const TICK_MS = 1_800;

const SVG =
  '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">' +
  '<circle class="hd-saved-tick__ring" cx="12" cy="12" r="11"></circle>' +
  '<path class="hd-saved-tick__mark" d="M7 12.5l3.2 3.2L17 9"></path></svg>';

/** Shows the tick at the top right of the box around `anchor` (or of the screen). */
export function flashSavedTick(anchor: Element | null): void {
  if (typeof document === "undefined" || !document.body) return;
  const scope = saveScopeOf(anchor);
  // One tick per box at a time: a second save restarts it.
  const key = scope ? (scope.dataset.savedTickId ??= String(Math.random()).slice(2)) : "screen";
  document.querySelectorAll(`.hd-saved-tick[data-for="${key}"]`).forEach((n) => n.remove());

  const tick = document.createElement("span");
  tick.className = "hd-saved-tick";
  tick.dataset.for = key;
  tick.setAttribute("aria-hidden", "true");
  tick.innerHTML = SVG;
  document.body.appendChild(tick);

  const place = () => {
    const vw = document.documentElement.clientWidth || window.innerWidth;
    const bar = document.querySelector(".app-topbar")?.getBoundingClientRect().bottom ?? 0;
    const size = tick.offsetWidth || 24;
    let top = 12 + bar;
    let right = 12;
    if (scope) {
      const r = scope.getBoundingClientRect();
      top = Math.max(r.top + 10, bar + 8);
      right = Math.max(vw - r.right + 10, 8);
      // A box scrolled out of sight: keep the tick at the top of the screen instead.
      if (r.bottom < bar + size || r.top > window.innerHeight) top = bar + 8;
    }
    tick.style.top = `${Math.round(top)}px`;
    tick.style.right = `${Math.round(right)}px`;
  };
  place();
  const onMove = () => place();
  window.addEventListener("scroll", onMove, { passive: true, capture: true });
  window.addEventListener("resize", onMove, { passive: true });
  window.setTimeout(() => {
    window.removeEventListener("scroll", onMove, { capture: true });
    window.removeEventListener("resize", onMove);
    tick.remove();
  }, TICK_MS);
}
