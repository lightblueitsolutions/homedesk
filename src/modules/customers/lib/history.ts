import type { HistoryChange } from "../types";

/** The columns of one typed address all read as "address". */
const ADDRESS_PARTS = new Set([
  "address_text",
  "address_line1",
  "address_line2",
  "address_line3",
  "city",
  "state_code",
  "country_code",
]);

/** Which words name an edit: each once, in the order of the record. */
export function changedFields(change: Pick<HistoryChange, "fields">): string[] {
  const keys = (change.fields ?? []).map((f) =>
    ADDRESS_PARTS.has(f) ? "address" : f === "label_text" ? "label" : f,
  );
  return [...new Set(keys)];
}

/** How a payment line reads: a promise to pay later is not a payment. */
export const paymentKind = (p: { kind: string; is_pay_later: boolean }): string =>
  p.is_pay_later && (p.kind === "final" || p.kind === "advance") ? "pay_later" : p.kind;
