import { describe, expect, it } from "vitest";
import { readFileSync, readdirSync } from "node:fs";
import {
  CATALOGUE_START,
  EMAIL_ALWAYS,
  NOTIFICATION_EVENTS,
  SAMPLE_VALUES,
  STAFF_EVENTS,
  editableText,
  fillTemplate,
  isNewEvent,
  placeholdersIn,
  unknownPlaceholders,
  type NotificationEvent,
} from "./catalogue";
import { PUSH_EVENTS } from "@/modules/messaging/model";
import messaging from "@/locales/en/messaging.json";

const MIGRATIONS = "supabase/migrations";
const allSql = readdirSync(MIGRATIONS)
  .filter((f) => f.endsWith(".sql"))
  .sort()
  .map((f) => readFileSync(`${MIGRATIONS}/${f}`, "utf8"));

/**
 * Every event key any database function passes to app.notify, or to app.earnings_tell, which hands it on
 * (third argument, incl. case ... end).
 */
function notifiedKeys(): Set<string> {
  const keys = new Set<string>();
  for (const sql of allSql) {
    for (const m of sql.matchAll(/app\.(?:notify|earnings_tell)\(\s*[^,()]+,\s*[^,()]+,\s*/g)) {
      const rest = sql.slice(m.index! + m[0].length, m.index! + m[0].length + 300);
      const head = rest.startsWith("case")
        ? rest.slice(0, rest.search(/\bend\b/) + 3)
        : rest.split(",")[0]!;
      for (const k of head.matchAll(/'([a-z_]+\.[a-z_]+)'/g)) keys.add(k[1]!);
    }
  }
  return keys;
}

describe("notification event catalogue (standard 6.1 §11.3, DL-3520)", () => {
  it("has unique keys in module.event form", () => {
    const keys = NOTIFICATION_EVENTS.map((e) => e.key);
    expect(new Set(keys).size).toBe(keys.length);
    for (const k of keys) expect(k).toMatch(/^[a-z_]+\.[a-z_]+$/);
  });

  it("lists every event the database notifies, and nothing it never notifies", () => {
    const db = notifiedKeys();
    expect(db.size).toBeGreaterThan(20);
    expect(new Set(STAFF_EVENTS.map((e) => e.key))).toEqual(db);
  });

  it("holds the same always-on emails as the database's app.email_always_events()", () => {
    // 99_security_notices compares this line with the function itself.
    const sql = readFileSync("supabase/tests/database/99_security_notices.test.sql", "utf8");
    const line = sql.split("\n").find((l) => l.startsWith("\\set notices"))!;
    expect([...line.matchAll(/''([a-z_.]+)''/g)].map((m) => m[1])).toEqual([...EMAIL_ALWAYS]);
    for (const key of EMAIL_ALWAYS)
      expect(STAFF_EVENTS.find((e) => e.key === key)?.channels, key).toContain("email");
  });

  it("matches the database mirror app.notification_catalogue() exactly", () => {
    // The database test compares these lines with the function itself (99_std_notifications).
    const sql = readFileSync("supabase/tests/database/99_std_notifications.test.sql", "utf8");
    const rows = [...sql.matchAll(/\('([a-z_.]+)', (true|false), array\[([^\]]*)\]/g)].map((m) => ({
      key: m[1]!,
      push: m[2] === "true",
      placeholders: [...m[3]!.matchAll(/'([a-z_]+)'/g)].map((x) => x[1]!),
    }));
    const byKey = (a: { key: string }, b: { key: string }) => a.key.localeCompare(b.key);
    expect(rows.sort(byKey)).toEqual(
      STAFF_EVENTS.map((e) => ({
        key: e.key,
        push: e.defaults.includes("push"),
        placeholders: [...e.placeholders],
      })).sort(byKey),
    );
  });

  it("push is on by default for exactly the events that pushed before", () => {
    expect(
      new Set(STAFF_EVENTS.filter((e) => e.defaults.includes("push")).map((e) => e.key)),
    ).toEqual(new Set(PUSH_EVENTS));
  });

  it("each staff event offers exactly the placeholders of its default text, each with a sample", () => {
    const events = messaging.events as unknown as Record<string, Record<string, string>>;
    for (const e of STAFF_EVENTS) {
      const [mod, ev] = e.key.split(".") as [string, string];
      const text = events[mod]?.[ev];
      expect(text, e.key).toBeTruthy();
      expect(new Set(placeholdersIn(editableText(text!))), e.key).toEqual(new Set(e.placeholders));
      for (const p of e.placeholders) expect(SAMPLE_VALUES[p], p).toBeTruthy();
    }
  });

  it("staff events always have the bell; customer events name where their texts live", () => {
    for (const e of STAFF_EVENTS) {
      expect(e.defaults).toContain("in_app");
      expect(e.channels).toEqual(["in_app", "push", "email"]);
    }
    const sms = allSql.join("\n");
    for (const e of NOTIFICATION_EVENTS.filter((x) => x.audience === "customer")) {
      expect(e.channels.length).toBeGreaterThan(0);
      for (const c of e.channels) {
        const src = e.source?.[c as "sms" | "whatsapp_link"];
        expect(src, `${e.key} ${c}`).toBeTruthy();
        expect(sms.includes(`'${src}'`), `${e.key} ${c} ${src}`).toBe(true);
        expect(e.managedAt?.[c as "sms" | "whatsapp_link"]).toBeTruthy();
      }
    }
  });

  it("every event has a plain-words name on the settings screens, and no name is left over", () => {
    const groups = (messaging as { rules: { eventNames: Record<string, Record<string, string>> } })
      .rules.eventNames;
    const names = Object.entries(groups).flatMap(([m, g]) =>
      Object.entries(g).map(([k, v]) => [`${m}.${k}`, v] as const),
    );
    const byKey = new Map<string, string>(names);
    for (const e of NOTIFICATION_EVENTS) expect(byKey.get(e.key), e.key).toBeTruthy();
    expect([...byKey.keys()].sort()).toEqual(NOTIFICATION_EVENTS.map((e) => e.key).sort());
  });
});

describe("template helpers (§11.4)", () => {
  const ev = STAFF_EVENTS.find((e) => e.key === "jobs.pending_lead_reminder")!;

  it("finds placeholders the event does not offer", () => {
    expect(unknownPlaceholders(ev, "{job_number} after {length}")).toEqual([]);
    expect(unknownPlaceholders(ev, "{job_number} for {customer_name} {}")).toEqual([
      "customer_name",
      "",
    ]);
  });

  it("fills values as plain text and leaves unknown ones empty", () => {
    expect(
      fillTemplate("Lead {job_number} in {workspace}{x}", { job_number: "PD-1", workspace: "<b>" }),
    ).toBe("Lead PD-1 in <b>");
  });

  it("shows New only for events added after the start and never saved", () => {
    const later: NotificationEvent = { ...ev, key: "jobs.later", since: "2027-01-05" };
    expect(isNewEvent(ev, new Set())).toBe(false);
    expect(isNewEvent(later, new Set())).toBe(true);
    expect(isNewEvent(later, new Set(["jobs.later"]))).toBe(false);
    expect(CATALOGUE_START).toBe("2026-12-12");
  });
});
