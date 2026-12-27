// Regional settings and the formatting that uses them (standard v4.1 §2.4, §3.5). Framework-free
// and safe in the browser: the server reads the settings once (getRegionalSettings in ./server.ts)
// and passes the plain object to client screens, which format with these functions.
//
// For later steps:
//  - Step 5 (phone numbers) reads `phoneCountryCode` and `countryCode` from the same object.
//  - Step 6 (addresses) reads `countryCode` and `stateCode`, and the state list (./server.ts).
//  - Step 7 (branch overrides) adds branch columns; getRegionalSettings(tenantId, branchId) then
//    returns the branch's value where set, else the company's. The shape below stays the same.

export const TIME_FORMATS = ["12h", "24h"] as const;
export const DATE_FORMATS = [
  "DD/MM/YYYY",
  "MM/DD/YYYY",
  "YYYY-MM-DD",
  "DD-MM-YYYY",
  "DD.MM.YYYY",
  "D MMM YYYY",
] as const;
export const NUMBER_FORMATS = [
  "comma_dot",
  "indian",
  "dot_comma",
  "space_comma",
  "apostrophe_dot",
] as const;

export type TimeFormat = (typeof TIME_FORMATS)[number];
export type DateFormat = (typeof DATE_FORMATS)[number];
export type NumberFormat = (typeof NUMBER_FORMATS)[number];

/** One company's (later: one branch's) regional settings. Every field is always filled. */
export interface RegionalSettings {
  /** ISO 3166-1 alpha-2, e.g. "IN". */
  countryCode: string;
  /** ISO 3166-2 code (e.g. "IN-KL") when the country has a list, else free text; null when not given. */
  stateCode: string | null;
  /** "+91". */
  phoneCountryCode: string;
  /** IANA name, e.g. "Asia/Kolkata". Never the browser's own time zone. */
  timeZone: string;
  /** ISO 4217, e.g. "INR". */
  currencyCode: string;
  timeFormat: TimeFormat;
  dateFormat: DateFormat;
  numberFormat: NumberFormat;
}

/** A country on the list, with what choosing it fills in. */
export interface RegionCountry {
  code: string;
  /** English name, worked out on the server so the server and browser show the same text. */
  name: string;
  phoneCode: string;
  timeZone: string;
  currencyCode: string;
  timeFormat: TimeFormat;
  dateFormat: DateFormat;
  numberFormat: NumberFormat;
  /** Standard 2.3: the month, 1 to 12, a financial year usually starts in here. */
  financialYearStartMonth?: number;
  /** Standard 12.5 (step 6): what the postal code is called here. */
  postalLabel?: PostalLabel;
  /** Postal code pattern after trimming and upper case; null when the country uses none. */
  postalPattern?: string | null;
  /** A sample postal code, shown as the field's placeholder. */
  postalExample?: string | null;
  /** Addresses here need a state or region. */
  hasStates?: boolean;
}

export const POSTAL_LABELS = [
  "pin_code",
  "zip_code",
  "postcode",
  "postal_code",
  "eircode",
] as const;
export type PostalLabel = (typeof POSTAL_LABELS)[number];
export const isPostalLabel = (v: unknown): v is PostalLabel =>
  typeof v === "string" && (POSTAL_LABELS as readonly string[]).includes(v);

export interface RegionState {
  code: string;
  countryCode: string;
  name: string;
}

export const isTimeFormat = (v: unknown): v is TimeFormat =>
  typeof v === "string" && (TIME_FORMATS as readonly string[]).includes(v);
export const isDateFormat = (v: unknown): v is DateFormat =>
  typeof v === "string" && (DATE_FORMATS as readonly string[]).includes(v);
export const isNumberFormat = (v: unknown): v is NumberFormat =>
  typeof v === "string" && (NUMBER_FORMATS as readonly string[]).includes(v);

/** The country's name in English, from the browser's or server's own list (no stored names). */
export function countryName(code: string): string {
  try {
    return new Intl.DisplayNames(["en"], { type: "region" }).of(code) ?? code;
  } catch {
    return code;
  }
}

/** Making a formatter takes far longer than using it, and a long report uses it 200,000 times. */
const formatters = new Map<string, Intl.DateTimeFormat>();

function parts(date: Date, timeZone: string, opts: Intl.DateTimeFormatOptions) {
  const key = `${timeZone}|${JSON.stringify(opts)}`;
  let formatter = formatters.get(key);
  if (!formatter) {
    formatter = new Intl.DateTimeFormat("en-GB", { timeZone, ...opts });
    formatters.set(key, formatter);
  }
  const list = formatter.formatToParts(date);
  return (type: Intl.DateTimeFormatPartTypes) => list.find((p) => p.type === type)?.value ?? "";
}

/** Month names in English. A fixed list: browsers and servers disagree on "Sep" and "Sept". */
export const MONTHS = [
  "January",
  "February",
  "March",
  "April",
  "May",
  "June",
  "July",
  "August",
  "September",
  "October",
  "November",
  "December",
];

/** The date in the company's time zone and date format, e.g. "10/12/2026" or "10 Dec 2026". */
export function formatDate(
  date: Date,
  rs: Pick<RegionalSettings, "timeZone" | "dateFormat">,
): string {
  const get = parts(date, rs.timeZone, {
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
  });
  const dd = get("day");
  const mm = get("month");
  const yyyy = get("year");
  switch (rs.dateFormat) {
    case "MM/DD/YYYY":
      return `${mm}/${dd}/${yyyy}`;
    case "YYYY-MM-DD":
      return `${yyyy}-${mm}-${dd}`;
    case "DD-MM-YYYY":
      return `${dd}-${mm}-${yyyy}`;
    case "DD.MM.YYYY":
      return `${dd}.${mm}.${yyyy}`;
    case "D MMM YYYY":
      return `${Number(dd)} ${MONTHS[Number(mm) - 1]!.slice(0, 3)} ${yyyy}`;
    default:
      return `${dd}/${mm}/${yyyy}`;
  }
}

/** The time in the company's time zone and clock, e.g. "4:05 PM" or "16:05" (with seconds if asked). */
export function formatTime(
  date: Date,
  rs: Pick<RegionalSettings, "timeZone" | "timeFormat">,
  opts: { seconds?: boolean } = {},
): string {
  const twelve = rs.timeFormat === "12h";
  const get = parts(date, rs.timeZone, {
    hour: twelve ? "numeric" : "2-digit",
    minute: "2-digit",
    second: opts.seconds ? "2-digit" : undefined,
    hourCycle: twelve ? "h12" : "h23",
  });
  const hm = `${get("hour")}:${get("minute")}${opts.seconds ? `:${get("second")}` : ""}`;
  return twelve ? `${hm} ${get("dayPeriod").toUpperCase()}` : hm;
}

/** Date and time together, e.g. "10/12/2026, 4:05 PM". */
export function formatDateTime(
  date: Date,
  rs: RegionalSettings,
  opts?: { seconds?: boolean },
): string {
  return `${formatDate(date, rs)}, ${formatTime(date, rs, opts)}`;
}

const GROUPING: Record<NumberFormat, { group: string; decimal: string }> = {
  comma_dot: { group: ",", decimal: "." },
  indian: { group: ",", decimal: "." },
  dot_comma: { group: ".", decimal: "," },
  space_comma: { group: " ", decimal: "," },
  apostrophe_dot: { group: "'", decimal: "." },
};

/**
 * A number in the company's number format, e.g. 100000 -> "1,00,000.00" (indian) or
 * "100.000,00" (dot_comma). `decimals` defaults to 2. Done by hand so every browser shows the same.
 */
export function formatNumber(
  value: number,
  rs: Pick<RegionalSettings, "numberFormat">,
  decimals = 2,
): string {
  if (!Number.isFinite(value)) return "";
  const { group, decimal } = GROUPING[rs.numberFormat] ?? GROUPING.comma_dot;
  const digits = Math.abs(value).toFixed(decimals);
  const [whole = "0", frac] = digits.split(".");
  let grouped: string;
  if (rs.numberFormat === "indian" && whole.length > 3) {
    const head = whole.slice(0, -3);
    const tail = whole.slice(-3);
    grouped = `${head.replace(/\B(?=(\d{2})+(?!\d))/g, group)}${group}${tail}`;
  } else {
    grouped = whole.replace(/\B(?=(\d{3})+(?!\d))/g, group);
  }
  // A value that rounds to nothing has no minus sign.
  const minus = value < 0 && /[1-9]/.test(digits) ? "-" : "";
  return `${minus}${grouped}${frac ? `${decimal}${frac}` : ""}`;
}

/** An amount with its currency code in front, e.g. "INR 1,00,000.00". */
export function formatMoney(
  value: number,
  rs: Pick<RegionalSettings, "numberFormat" | "currencyCode">,
): string {
  return `${rs.currencyCode} ${formatNumber(value, rs)}`;
}

/** The company row fields that regional settings come from. */
export interface CompanyRegionalRow {
  country_code: string;
  state_code: string | null;
  phone_country_code: string;
  time_zone: string;
  currency_code: string;
  time_format: string;
  date_format: string;
  number_format: string;
}

/** A branch's own formats; every field null means "use the company's" (standard 3.4). */
export interface BranchOverrides {
  country_code: string | null;
  state_code: string | null;
  phone_country_code: string | null;
  time_zone: string | null;
  time_format: string | null;
  date_format: string | null;
  number_format: string | null;
}

/** Branch value where set, else company value (standard 3.5). Pure, so it is unit tested. */
export function resolveRegional(
  row: CompanyRegionalRow,
  own: BranchOverrides | null,
): RegionalSettings {
  const pick = <K extends keyof BranchOverrides>(k: K): string => (own?.[k] ?? row[k]) as string;
  const time = pick("time_format");
  const date = pick("date_format");
  const number = pick("number_format");
  // A branch in another country has no company state: its own state, or none.
  const stateCode = own?.country_code ? own.state_code : (own?.state_code ?? row.state_code);
  return {
    countryCode: pick("country_code"),
    stateCode: stateCode ?? null,
    phoneCountryCode: pick("phone_country_code"),
    timeZone: pick("time_zone"),
    currencyCode: row.currency_code,
    timeFormat: isTimeFormat(time) ? time : "24h",
    dateFormat: isDateFormat(date) ? date : "YYYY-MM-DD",
    numberFormat: isNumberFormat(number) ? number : "comma_dot",
  };
}
