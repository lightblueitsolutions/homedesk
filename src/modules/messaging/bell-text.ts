// What a notification says. Apart from model.ts, so that the bell can fetch the wording of all events
// only when there is something in it (DL-5751).
import { en } from "@/locales/en/index.generated";
import type { Formats } from "@/core/regional/bound";
import type { BellItem } from "./model";

const EVENT_TEXT = en.messaging.events as unknown as Record<
  string,
  Record<string, string> | string
>;

const MONEY_FIGURES = ["amount", "received", "held", "difference"];

/** The language key and values for a notification's text. */
export function bellText(
  item: Pick<BellItem, "event_key" | "params">,
  formats: Pick<Formats, "duration" | "money" | "day">,
): {
  key: string;
  vars: Record<string, string>;
} {
  const vars: Record<string, string> = {};
  for (const [k, v] of Object.entries(item.params ?? {})) {
    if (typeof v === "string" || typeof v === "number") vars[k] = String(v);
  }
  // Money events carry plain figures; each reader sees them as their company writes them.
  if (item.event_key.startsWith("money.")) {
    for (const k of MONEY_FIGURES) if (vars[k] !== undefined) vars[k] = formats.money(vars[k]);
    if (vars.day) vars.day = formats.day(vars.day);
  }
  // "3 h 5 min", not "185 min".
  if (vars.minutes)
    vars.length = formats.duration(Number(vars.minutes), {
      hoursOnly: item.event_key.startsWith("jobs.delay_"),
    });
  if (/^\d{4}-\d{2}-\d{2}$/.test(vars.day ?? "")) vars.date = formats.day(vars.day);
  const [module, name] = /^[a-z_]+\.[a-z_]+$/.test(item.event_key) ? item.event_key.split(".") : [];
  const group = module ? EVENT_TEXT[module] : undefined;
  // An event can have several wordings (a quiet day, a day not closed); one it does not know falls
  // back to its plain one.
  const worded = `${name}_${vars.variant}`;
  const has = (k: string) =>
    typeof group === "object" && Object.hasOwn(group, k) && typeof group[k] === "string";
  const event = vars.variant && has(worded) ? worded : name;
  const known = event !== undefined && has(event);
  return { key: known ? `messaging.events.${module}.${event}` : "messaging.events.fallback", vars };
}
