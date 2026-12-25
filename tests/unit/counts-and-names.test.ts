// Words that agree with their number, and names that never belong in a screen text (DL-5406).
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { t } from "@/core/i18n";

const dir = join(__dirname, "../../src/locales/en");
const texts: [string, string][] = [];
const walk = (node: unknown, path: string) => {
  if (typeof node === "string") texts.push([path, node]);
  else if (node && typeof node === "object")
    for (const [k, v] of Object.entries(node)) walk(v, `${path}.${k}`);
};
for (const f of readdirSync(dir).filter((f) => f.endsWith(".json")))
  walk(JSON.parse(readFileSync(join(dir, f), "utf8")), f.replace(/\.json$/, ""));

/** A limit or a range ("up to {max} rows", "2 to {max} days") is never one. */
const NEVER_ONE = /(?:up to|at most|more than|{min} to) \{\w+\}/i;
/** Texts whose number is never one, or that have their own text for one. */
const OWN_TEXT_FOR_ONE = new Set([
  "jobs.entry.tripBody", // a trip has two workspaces or more
  "jobs.sheet.createdTrip",
  "audit.download.hint",
  "incentiveCalculator.chartAlt", // the last job count on the chart's scale
  "leads.import.partFailed",
  "leads.import.progress", // "of {total} rows": more than one part is being sent
  "setup.summary", // seven steps
  "fieldExtras.batches.oneVehicle", // a batch has two orders or more
  "settings.workspaces.minutes",
]);
/** Known wrong, waiting for its approval card: the check counts this file as Tier C by its name. */
const WAITING_FOR_CARD = new Set(["retention.preview", "retention.confirmBody"]);
const COUNTED =
  /\{\w+\} (?:(?:more|other|new|open|sent|completed|stored|location|pin) )?(?!min\b|h\b|d\b|MB\b)(people|staff members|[a-z]+[^s\W]s)\b(?! (?:a|an|the)\b)/;
/** Words that end in "s" after a value without counting it: "{name} wants". */
/** The company's own words and names: never numbers. */
const NOT_A_NUMBER = /\{(?:a?loc|locs|lochead|label)\}/gi;
const VERBS =
  /\} (?:is|has|was|uses|wants|does|offers|holds|expires|works|serves|adds|closes|chooses|lists|stays|appears|ends|needs|settings|comparisons|formats|vs|its|this|as|address)\b/;

/** The text without its `{number|one|many}` forms. */
const outsideForms = (v: string) => v.replace(/\{\w+\|(?:[^{}]|\{\w+\})*\}/g, "");

describe("counts", () => {
  it("reads right for one and for many", () => {
    expect(t("access.admin.roles.peopleCount", { count: 1 })).toBe("1 person");
    expect(t("access.admin.roles.peopleCount", { count: 0 })).toBe("0 people");
    expect(t("access.admin.roles.peopleCount", { count: "1,204" })).toBe("1,204 people");
    expect(t("announcements.moreWaiting", { count: 1 })).toBe("1 more announcement is waiting.");
  });

  it("every counted word in the language files has its form for one", () => {
    const wrong = texts
      .filter(([k, v]) => !OWN_TEXT_FOR_ONE.has(k) && !NEVER_ONE.test(v))
      .filter(([, v]) =>
        COUNTED.test(v.replace(NOT_A_NUMBER, "").replace(new RegExp(VERBS, "g"), "}")),
      )
      .map(([k, v]) => `${k}: ${v}`);
    // Exactly these, so the list goes when the texts are put right.
    expect(new Set(wrong.map((w) => w.split(": ")[0]))).toEqual(WAITING_FOR_CARD);
  });

  it("counts the company's own word for a place too", () => {
    const words = { Loc: "Store", loc: "store", locs: "stores" };
    expect(t("announcements.audience.both", { ...words, branches: 1, roles: 2 })).toBe(
      "1 store, 2 roles",
    );
    expect(
      texts.filter(([, v]) => /\{(?:count|n|branches)\} \{locs?\}/.test(outsideForms(v))),
    ).toEqual([]);
  });

  it("no text writes (s) instead", () => {
    expect(texts.filter(([, v]) => /\w\(s\)/.test(v)).map(([k]) => k)).toEqual([]);
  });
});

describe("names in screen texts", () => {
  it("the maker's name is always in full capitals", () => {
    const wrong = texts.filter(([, v]) =>
      /light\s*blue/i.test(v.replaceAll("LIGHT BLUE IT SOLUTIONS", "")),
    );
    expect(wrong.map(([k]) => k)).toEqual([]);
  });

  it("the Plans page says prices are not set yet, and names no person", () => {
    expect(t("platform.plans.intro")).toContain("Prices are not set yet");
    expect(texts.filter(([, v]) => /\bset by [A-Z]/.test(v)).map(([k]) => k)).toEqual([]);
  });
});
