import { GROUPING } from "./grouping.generated";

/** The calling codes of two digits; those of one are 1 and 7, and all others have three. */
const TWO =
  "20 27 30 31 32 33 34 36 39 40 41 43 44 45 46 47 48 49 51 52 53 54 55 56 57 58 60 61 62 63 64 65 66 81 82 84 86 90 91 92 93 94 95 98";
const TWO_DIGITS = new Set(TWO.split(" "));

/** The calling code that a number starts with, without the +; "" while it is too short to say. */
export function codeOf(digits: string): string {
  if (/^[17]/.test(digits)) return digits[0]!;
  if (TWO_DIGITS.has(digits.slice(0, 2))) return digits.slice(0, 2);
  return digits.length >= 3 && digits[0] !== "0" ? digits.slice(0, 3) : "";
}

const shapes = new Map<string, RegExp>();
const whole = (shape: string): RegExp => {
  let r = shapes.get(shape);
  if (!r) shapes.set(shape, (r = new RegExp(`^(?:${shape})$`)));
  return r;
};

/** How the country writes this number, when it has the length and the start of one. */
const shapeOf = (code: string, national: string): readonly string[] | undefined =>
  GROUPING[code]?.find(
    ([shape, , starts]) =>
      whole(shape!).test(national) && (!starts || new RegExp(`^(?:${starts})`).test(national)),
  );

/**
 * A national number as its own country writes it. The countries a company can choose have their own
 * grouping; a number of another country stands in threes. The server and every browser write the
 * same text, whether or not the number plans have arrived.
 */
export function groupNational(code: string, national: string): string {
  if (!GROUPING[code]) return national.replace(/(\d{3})(?=\d{3})/g, "$1 ");
  const shape = shapeOf(code, national);
  return shape ? national.replace(whole(shape[0]!), shape[1]!) : national;
}

/** Whether a national number is as long as its country's numbers are, by the shapes known here. */
export const hasWholeShape = (code: string, national: string): boolean =>
  GROUPING[code] ? shapeOf(code, national) !== undefined : national.length >= 6;
