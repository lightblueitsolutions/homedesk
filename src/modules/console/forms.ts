import type { Html } from "./html";
import type { Out } from "./server/door";

export type Option = readonly [value: string, label: string];

export interface Field {
  name: string;
  label: string;
  type?: "text" | "number" | "date" | "email" | "tel" | "password" | "select" | "area" | "hidden";
  options?: Option[];
  value?: string;
  hint?: string;
  optional?: boolean;
  max?: number;
  /** The first and the last day a date box takes. */
  days?: readonly [string, string];
  inputmode?: "numeric" | "decimal";
  autocomplete?: string;
}

export type Typed = Record<string, string>;

/** One form of the console: its boxes, the one checked action it runs, and what comes back. */
export interface FormSpec {
  id: string;
  title: string;
  intro?: string;
  fields: Field[];
  submit: string;
  /** The console_action it runs. */
  action: string;
  /** The Organisation ID it is about; null for product-wide actions. */
  org: string | null | ((typed: Typed) => string);
  /** Turns the typed text into the action's values. Left out: the typed text as it is. */
  values?: (typed: Typed) => Record<string, unknown> | { problem: string };
  /** Shows something once instead of "Saved" (a one-time link). */
  result?: (out: Out, typed: Typed) => Html | null;
  /** The "done" word to show after saving; "saved" when left out. */
  done?: (out: Out) => string;
  /** Where to go after saving; the same page when left out. */
  next?: (typed: Typed) => string;
  /** Runs something other than console_action (new backup codes). */
  run?: () => Promise<Out>;
  /** Taken when it is sent, but not on the page: a form that has already done its work. */
  unseen?: boolean;
}
