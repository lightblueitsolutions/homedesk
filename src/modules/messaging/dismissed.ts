// The waiting-order alerts dismissed on this device (DL-5405). Only notification ids are kept, and
// only those still unread at the last Dismiss, so the list never grows.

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
    window.localStorage.setItem(KEY, JSON.stringify(ids));
  } catch {
    // Private windows may refuse storage; the choice then lasts until the page closes.
  }
}
