import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import type { Amount, ResultRow } from "./model";

// Texts of one line of a result. The page and the downloaded file say the same.

/** The lines of the file a bill number is on, the first `most` of them. */
export function linesText(r: ResultRow, most: number, f: Formats): string {
  const all = r.file_lines ?? (r.file_row_number ? [r.file_row_number] : []);
  const text = all.slice(0, most).join(", ");
  return all.length > most
    ? t("matching.result.moreLines", { lines: text, count: f.count(all.length - most) })
    : text;
}

/** Why a line could not be read, or where HomeDesk has something close. */
export function noteText(r: ResultRow, f: Formats): string | null {
  if (r.problem) return t(`matching.result.unread.${r.problem}`);
  if (!r.hint) return null;
  return t(`matching.result.hints.${r.hint}`, {
    value: (r.hint === "other_date" ? f.day(r.hint_value) : r.hint_value) ?? "",
  });
}

/** Billing less HomeDesk, without the tiny remainder of a computer: 110 - 100.1 is 9.9. */
export const differenceBetween = (billing: Amount | null, homedesk: Amount | null): number =>
  Math.round((Number(billing ?? 0) - Number(homedesk ?? 0)) * 10_000) / 10_000;
export const differenceOf = (r: ResultRow): number =>
  differenceBetween(r.billing_amount, r.homedesk_amount);
