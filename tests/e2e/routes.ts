/**
 * Every route the browser gates visit. A module thread adds its routes here, and the
 * checkbox ban, sideways-scroll and accessibility gates cover them automatically.
 * `kind: "field"` routes are checked at phone widths first (Playbook 6.1).
 */
export interface RouteEntry {
  path: string;
  kind: "staff" | "field";
}

export const routes: RouteEntry[] = [
  { path: "/", kind: "staff" },
  { path: "/components", kind: "staff" },
  { path: "/field", kind: "field" },
  { path: "/customers", kind: "staff" },
  { path: "/customers/c0000000-0000-4000-8000-000000000001", kind: "staff" },
  { path: "/customers/import", kind: "staff" },
  { path: "/customers/flags", kind: "staff" },
  { path: "/search?q=sample", kind: "staff" },
];

const range = (from: number, to: number, step: number) =>
  Array.from({ length: Math.floor((to - from) / step) + 1 }, (_, i) => from + i * step);

/** Playbook 6.1, plus the Windows laptop widths and 360 Ibrahim asked for. */
export const staffWidths = [
  ...new Set([360, 390, 768, ...range(1024, 2560, 64), 1280, 1366, 1440, 1536, 1920]),
].sort((a, b) => a - b);
export const fieldWidths = [320, 360, 375, 390, 412, 430, 768];
