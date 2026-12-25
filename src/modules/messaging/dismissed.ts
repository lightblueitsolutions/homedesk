// The waiting-order alerts dismissed on this device (DL-5405). Only notification ids are kept, and
// only the last 200, so the list never grows without end. A shared device keeps each person's own:
// every person's notices have ids of their own.

const KEY = "homedesk.dismissedAlerts";

export function dismissedAlerts(): string[] {
  try {
    const v: unknown = JSON.parse(window.localStorage.getItem(KEY) ?? "[]");
    return Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : [];
  } catch {
    return [];
  }
}

export function keepDismissedAlerts(ids: string[]): void {
  try {
    const all = [...new Set([...dismissedAlerts(), ...ids])];
    window.localStorage.setItem(KEY, JSON.stringify(all.slice(-200)));
  } catch {
    // Private windows may refuse storage; the choice then lasts until the page closes.
  }
}
