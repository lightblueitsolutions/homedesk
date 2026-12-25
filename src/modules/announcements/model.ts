// Announcements (Phase 3 section 11): types and small rules shared by the screens and the server.
// Nothing here touches the database.

/** Reasons the database gives for refusing an announcement action (HINT keys). */
export const ERROR_KEYS = [
  "not_signed_in",
  "not_allowed",
  "not_found",
  "value_invalid",
  "audience_invalid",
  "branch_not_allowed",
  "dates_invalid",
  "failed",
] as const;
export type AnnouncementErrorKey = (typeof ERROR_KEYS)[number];
const KNOWN = new Set<string>(ERROR_KEYS);

export type AnnouncementResult<T> =
  { ok: true; data: T } | { ok: false; errors: AnnouncementErrorKey[] };

export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): AnnouncementErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as AnnouncementErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  return ["failed"];
}

export const isUuid = (v: unknown): v is string =>
  typeof v === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

/** An announcement addressed to the signed-in person, with their own read state. */
export interface MyAnnouncement {
  id: string;
  title: string;
  message: string;
  mustAcknowledge: boolean;
  showFrom: string;
  showUntil: string;
  /** Still inside its "show until" time. */
  isShowing: boolean;
  sender: string | null;
  readAt: string | null;
  isAcknowledged: boolean;
}

export type SentState = "scheduled" | "showing" | "ended" | "withdrawn";

/** An announcement the signed-in person follows, with how many have read it. */
export interface SentAnnouncement {
  id: string;
  title: string;
  message: string;
  mustAcknowledge: boolean;
  showFrom: string;
  showUntil: string;
  state: SentState;
  sender: string | null;
  isMine: boolean;
  branchCount: number;
  roleCount: number;
  recipients: number;
  read: number;
  acknowledged: number;
}

export interface Reader {
  name: string;
  readAt: string | null;
  isAcknowledged: boolean;
}

export interface ReadList {
  id: string;
  title: string;
  mustAcknowledge: boolean;
  readers: Reader[];
  /** People of other branches it also went to: counted, not named (DL-5370). */
  others: number;
}

export interface Audience {
  allBranches: boolean;
  branches: { id: string; name: string }[];
  roles: { id: string; name: string }[];
}

type Raw = Record<string, unknown>;
const str = (v: unknown): string => (typeof v === "string" ? v : "");
const num = (v: unknown): number => (typeof v === "number" ? v : Number(v) || 0);

export function parseMine(rows: unknown): MyAnnouncement[] {
  if (!Array.isArray(rows)) return [];
  return rows.map((r: Raw) => ({
    id: str(r.id),
    title: str(r.title),
    message: str(r.message),
    mustAcknowledge: r.must_acknowledge === true,
    showFrom: str(r.show_from),
    showUntil: str(r.show_until),
    isShowing: r.is_showing === true,
    sender: typeof r.sender === "string" ? r.sender : null,
    readAt: typeof r.read_at === "string" ? r.read_at : null,
    isAcknowledged: r.is_acknowledged === true,
  }));
}

const STATES = new Set<string>(["scheduled", "showing", "ended", "withdrawn"]);

export function parseSent(rows: unknown): SentAnnouncement[] {
  if (!Array.isArray(rows)) return [];
  return rows.map((r: Raw) => ({
    id: str(r.id),
    title: str(r.title),
    message: str(r.message),
    mustAcknowledge: r.must_acknowledge === true,
    showFrom: str(r.show_from),
    showUntil: str(r.show_until),
    state: (STATES.has(str(r.state)) ? str(r.state) : "ended") as SentState,
    sender: typeof r.sender === "string" ? r.sender : null,
    isMine: r.is_mine === true,
    branchCount: num(r.branch_count),
    roleCount: num(r.role_count),
    recipients: num(r.recipients),
    read: num(r.read),
    acknowledged: num(r.acknowledged),
  }));
}

export function parseReadList(raw: unknown): ReadList | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Raw;
  return {
    id: str(r.id),
    title: str(r.title),
    mustAcknowledge: r.must_acknowledge === true,
    readers: (Array.isArray(r.readers) ? (r.readers as Raw[]) : []).map((x) => ({
      name: str(x.name),
      readAt: typeof x.read_at === "string" ? x.read_at : null,
      isAcknowledged: x.is_acknowledged === true,
    })),
    others: num(r.others),
  };
}

export function parseAudience(raw: unknown): Audience | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Raw;
  const list = (v: unknown) =>
    (Array.isArray(v) ? (v as Raw[]) : []).map((x) => ({ id: str(x.id), name: str(x.name) }));
  return { allBranches: r.all_branches === true, branches: list(r.branches), roles: list(r.roles) };
}

/** What the banner shows: showing now, not yet read (an acknowledgement is only done by pressing the button). */
export function bannerItems(list: MyAnnouncement[]): MyAnnouncement[] {
  return list.filter((a) => a.isShowing && a.readAt === null);
}

/** Names the people it is addressed to, in words the sender chose ("Everyone" or "3 branches, 1 role"). */
export function audienceWords(a: Pick<SentAnnouncement, "branchCount" | "roleCount">): {
  key: string;
  vars: { branches: number; roles: number };
} {
  const vars = { branches: a.branchCount, roles: a.roleCount };
  if (a.branchCount === 0 && a.roleCount === 0)
    return { key: "announcements.audience.everyone", vars };
  if (a.roleCount === 0) return { key: "announcements.audience.branches", vars };
  if (a.branchCount === 0) return { key: "announcements.audience.roles", vars };
  return { key: "announcements.audience.both", vars };
}

/** The local date-time text a date-time field holds ("2026-11-24T09:30") of this moment in a time zone. */
export function localInputValue(date: Date, timeZone: string): string {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  }).formatToParts(date);
  const get = (type: string) => parts.find((p) => p.type === type)?.value ?? "00";
  return `${get("year")}-${get("month")}-${get("day")}T${get("hour")}:${get("minute")}`;
}
