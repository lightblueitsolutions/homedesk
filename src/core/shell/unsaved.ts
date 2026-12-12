"use client";

/**
 * Knows whether the person has typed into a form that is not saved yet, so the update banner can
 * ask before it loads the new version (standard 6.1 section 9.6). Typing in any box marks the page
 * changed; sending the form, or opening another page, clears it. Boxes that never hold work (the
 * menu search) carry data-unsaved="ignore".
 */
let changed = false;
let started = false;

function onInput(e: Event) {
  const el = e.target as HTMLElement | null;
  if (!el || !(el instanceof HTMLElement)) return;
  if (el.closest('[data-unsaved="ignore"]')) return;
  if (el.matches("input, textarea, select, [contenteditable='true']")) changed = true;
}
function onSubmit() {
  changed = false;
}

/** Starts listening once for the whole app. Safe to call many times. */
export function watchUnsavedChanges(): void {
  if (started || typeof document === "undefined") return;
  started = true;
  document.addEventListener("input", onInput, true);
  document.addEventListener("change", onInput, true);
  document.addEventListener("submit", onSubmit, true);
}

export function hasUnsavedChanges(): boolean {
  return changed;
}

/** Another page is open now: what was typed on the last one is gone or saved. */
export function clearUnsavedChanges(): void {
  changed = false;
}
