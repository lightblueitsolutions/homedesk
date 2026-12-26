/**
 * From the words the reader saw to the bill's total. Money is in paise. The rule everywhere is
 * "not sure is null": a figure counts only when the bill itself proves it (its lines add up to it,
 * the amount in words says it, or cash less change gives it) or two separate looks agree on it.
 */

export type Box = { x0: number; y0: number; x1: number; y1: number };
export type Word = Box & { text: string };
type Row = { words: Word[]; text: string };
type Amount = { value: number | null; minus: boolean; box: Box | null };

export type ParsedBill = {
  rows: Row[];
  /** The total line's figure, or null when it could not be read or two totals differ. */
  first: number | null;
  /** Where that figure is, for a second, enlarged look. */
  box: Box | null;
  labelText: string;
  isClash: boolean;
  /** What the lines above the total add up to; the amount in words; cash less change. */
  sum: number | null;
  words: number | null;
  paid: number | null;
  /** Running sums of the figures above the total: used only beside two equal looks. */
  runs: number[];
};

const STRONG_LABEL =
  /\b(grand ?total|net ?(amount|amt|payable|total)|(amount|amt) ?(due|payable)|total ?(amount|amt|payable|due)|bill ?(amount|amt|total)|invoice ?(total|amount))\b/;
const NOT_THE_TOTAL =
  /\b(sub ?total|total ?(qty|quantity|items?|tax|discount|savings?|gst)|taxable)\b/;
const SUM_LINES_ABOVE = 14;
const RUN_LINES_ABOVE = 18;
const PAID_LINES_BELOW = 6;
const NUMBER_ROWS = 16;

const letters = (text: string) =>
  text
    .toLowerCase()
    .replace(/[^a-z ]/g, "")
    .trim();

/** "1,250.00" is 125000. Exactly two decimals, or it is not an amount. */
export function toPaise(text: string): number | null {
  const figure = text.replace(/^[^0-9]*?(?=[0-9])/, "").replace(/[^0-9.,]+$/, "");
  const m = figure.match(/^(\d{1,3}(?:[,.]\d{2,3})*|\d+)[.,](\d{2})$/);
  if (!m) return null;
  const whole = Number(m[1]!.replace(/[.,]/g, ""));
  return Number.isSafeInteger(whole) ? whole * 100 + Number(m[2]) : null;
}

/** Joins words that sit on one printed line, following a slight slope. */
function toRows(words: Word[]): Row[] {
  const lines: Word[][] = [];
  for (const word of [...words].sort((a, b) => a.x0 - b.x0)) {
    const middle = (word.y0 + word.y1) / 2;
    const height = word.y1 - word.y0;
    let best: Word[] | null = null;
    let bestGap = Infinity;
    for (const line of lines) {
      const last = line[line.length - 1]!;
      const gap = Math.abs((last.y0 + last.y1) / 2 - middle);
      const isAfter = last.x1 <= word.x0 + height * 0.6;
      if (isAfter && gap < bestGap && gap < Math.max(height, last.y1 - last.y0) * 0.55) {
        best = line;
        bestGap = gap;
      }
    }
    if (best) best.push(word);
    else lines.push([word]);
  }
  return lines
    .sort((a, b) => a[0]!.y0 - b[0]!.y0)
    .map((line) => ({ words: line, text: line.map((w) => w.text).join(" ") }));
}

/** The amount at the right end of a row. Marks without a digit are ignored; a split "967 .00" is joined. */
function rowAmount(row: Row): Amount {
  let words = row.words.filter((w) => /\d/.test(w.text));
  while (
    words.length > 1 &&
    /^\W*\w\W*$/.test(words.at(-1)!.text) &&
    toPaise(words.at(-2)!.text) !== null
  )
    words = words.slice(0, -1);
  const last = words.at(-1);
  if (!last) return { value: null, minus: false, box: null };
  const isMinus = (w: Word) => /^\W*[-–—~]/.test(w.text);
  const value = toPaise(last.text);
  const before = words.at(-2);
  if (value === null && before && last.x0 - before.x1 < (last.y1 - last.y0) * 1.2) {
    const joined = toPaise(before.text + last.text);
    if (joined !== null)
      return {
        value: joined,
        minus: isMinus(before),
        box: {
          x0: before.x0,
          y0: Math.min(before.y0, last.y0),
          x1: last.x1,
          y1: Math.max(before.y1, last.y1),
        },
      };
  }
  return { value, minus: isMinus(last), box: last };
}

const UNITS: Record<string, number> = Object.fromEntries([
  ..."zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen"
    .split(" ")
    .map((w, i) => [w, i] as const),
  ..."twenty thirty forty fifty sixty seventy eighty ninety"
    .split(" ")
    .map((w, i) => [w, (i + 2) * 10] as const),
]);
const SCALES: Record<string, number> = { thousand: 1e3, lakh: 1e5, lac: 1e5, crore: 1e7 };

/** "Rupees One Thousand Two Hundred Fifty Only" is 125000. Null for anything it does not fully know. */
export function amountInWords(text: string): number | null {
  const words = text
    .toLowerCase()
    .replace(/[^a-z]+/g, " ")
    .trim()
    .split(" ");
  if (!words.includes("only") && !words.includes("rupees")) return null;
  let total = 0;
  let part = 0;
  let known = 0;
  for (const word of words) {
    if (Object.hasOwn(UNITS, word)) {
      part += UNITS[word]!;
      known += 1;
    } else if (word === "hundred") {
      part *= 100;
      known += 1;
    } else if (Object.hasOwn(SCALES, word)) {
      total += part * SCALES[word]!;
      part = 0;
      known += 1;
    } else if (word === "paise") return null;
    else if (known && !["and", "rupees", "only"].includes(word)) return null;
  }
  return known > 1 && total + part > 0 ? (total + part) * 100 : null;
}

const signed = (row: Row, a: Amount) =>
  a.minus || /disc|less/.test(letters(row.text)) ? -(a.value ?? 0) : (a.value ?? 0);

/** Sub total, less discount, plus taxes. A rounding line is left out; an unreadable line spoils it. */
function sumAbove(rows: Row[], at: number): number | null {
  let start = -1;
  for (let i = at - 1; i >= 0 && i > at - SUM_LINES_ABOVE; i -= 1) {
    const label = letters(rows[i]!.text);
    if (/\b(sub ?total|taxable)\b/.test(label) || /^total\b/.test(label)) {
      start = i;
      break;
    }
  }
  if (start < 0) return null;
  let sum = rowAmount(rows[start]!).value;
  for (let i = start + 1; i < at && sum !== null; i += 1) {
    const row = rows[i]!;
    const label = letters(row.text);
    if (/round/.test(label) || !/\d/.test(row.text) || label.length < 3) continue;
    const amount = rowAmount(row);
    sum = amount.value === null ? null : sum + signed(row, amount);
  }
  return sum;
}

function runningSums(rows: Row[], at: number): number[] {
  const runs: number[] = [];
  let sum = 0;
  for (let i = at - 1; i >= 0 && i > at - RUN_LINES_ABOVE; i -= 1) {
    const row = rows[i]!;
    if (/round/.test(letters(row.text))) continue;
    const amount = rowAmount(row);
    if (amount.value === null) continue;
    sum += signed(row, amount);
    runs.push(sum);
  }
  return runs;
}

/** Cash given less change given back is the bill too. */
function cashLessChange(rows: Row[], at: number): number | null {
  let cash: number | null = null;
  let change: number | null = null;
  for (let i = at + 1; i < Math.min(rows.length, at + PAID_LINES_BELOW); i += 1) {
    const label = letters(rows[i]!.text);
    if (/\b(cash|tendered|received|paid)\b/.test(label) && cash === null)
      cash = rowAmount(rows[i]!).value;
    else if (/\b(change|return|balance)\b/.test(label)) change = rowAmount(rows[i]!).value;
  }
  return cash !== null && change !== null && cash > change ? cash - change : null;
}

export function parseBill(words: Word[]): ParsedBill {
  const rows = toRows(words.filter((w) => w.text.trim()));
  const strong: Array<Amount & { at: number }> = [];
  const weak: Array<Amount & { at: number }> = [];
  rows.forEach((row, at) => {
    const label = letters(row.text);
    if (NOT_THE_TOTAL.test(label) && !/grand/.test(label)) return;
    const isStrong = STRONG_LABEL.test(label);
    if (!isStrong && !/\btotal\b/.test(label)) return;
    const amount = rowAmount(row);
    if (amount.box) (isStrong ? strong : weak).push({ ...amount, at });
  });
  const totals = strong.length ? strong : weak.slice(-1);
  const hit = totals.at(-1);
  const isClash = new Set(totals.map((x) => x.value)).size > 1;
  let inWords: number | null = null;
  for (const row of rows) inWords = amountInWords(row.text) ?? inWords;
  return {
    rows,
    first: isClash ? null : (hit?.value ?? null),
    box: hit?.box ?? null,
    labelText: hit ? rows[hit.at]!.text : "",
    isClash,
    sum: hit ? sumAbove(rows, hit.at) : null,
    words: inWords,
    paid: hit ? cashLessChange(rows, hit.at) : null,
    runs: hit ? runningSums(rows, hit.at) : [],
  };
}

const near = (evidence: number | null, value: number) =>
  // A bill in whole rupees may have been rounded from its lines.
  evidence !== null && Math.abs(evidence - value) <= (value % 100 === 0 ? 51 : 1);

/** The bill's own sums or words say this figure. */
export const isProven = (bill: ParsedBill, value: number | null): value is number =>
  value !== null && (near(bill.sum, value) || near(bill.paid, value) || bill.words === value);

const isLikely = (bill: ParsedBill, value: number) =>
  [bill.sum, bill.paid, ...bill.runs].some((a) => a !== null && Math.abs(a - value) <= 101);

export type Decision = { total: number | null; why: string };

/** The total, or null with the reason it is not certain. `again` is the second look at the figure. */
export function decideTotal(bill: ParsedBill, again: number | null): Decision {
  const unsure = (why: string): Decision => ({ total: null, why });
  if (bill.isClash) return unsure("two totals");
  const { first } = bill;

  // One bill can misread the same figure the same way twice (0 as 6), so odd paise also need the
  // second look, and the cash paid may not say otherwise.
  for (const value of [first, again])
    if (isProven(bill, value)) {
      const hasPaise = value % 100 !== 0;
      const paidDiffers =
        bill.paid !== null && bill.paid !== value && Math.abs(bill.paid - value) < 100;
      return hasPaise && (first !== again || paidDiffers)
        ? unsure("paise not sure")
        : { total: value, why: "sums" };
    }

  // The rupee sign is often read as a digit: drop the first figure and ask the bill's sums again.
  for (const value of [first, again])
    if (value !== null) {
      const rest = String(value).slice(1);
      if (rest.length > 2 && rest[0] !== "0" && isProven(bill, Number(rest)))
        return { total: Number(rest), why: "sign" };
    }

  if (first !== null && first === again && isLikely(bill, first))
    return { total: first, why: "two looks and lines" };
  if (bill.sum !== null || bill.words !== null || bill.paid !== null)
    return unsure("sums disagree");
  if (first === null || first !== again) return unsure("two looks differ");
  const hasSign = /(rs|inr|[₹¥$€£%])[\s.):-]*\d/i.test(bill.labelText);
  return hasSign ? { total: first, why: "two looks" } : unsure("first figure may be a rupee sign");
}

/** The typed bill number, looked for near the top. Only an exact find counts, never an amount. */
export function numberSeen(rows: Row[], typed: string): boolean {
  const plain = (text: string) =>
    /\d[.,]\d/.test(text) ? "" : text.toUpperCase().replace(/[^A-Z0-9]/g, "");
  const wanted = plain(typed);
  if (wanted.length < 2) return false;
  return rows
    .slice(0, NUMBER_ROWS)
    .some((row) =>
      row.words.some(
        (word, i) =>
          plain(word.text) === wanted ||
          (i > 0 && plain(row.words[i - 1]!.text + word.text) === wanted),
      ),
    );
}
