import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { textOr } from "@/core/i18n";

// A screen that shows the text of a stored value (`jobs.source.${order_source}`) needs a text for every
// value the database takes. Two places an address's point can come from, and orders from the booking
// link, had none: the screen showed the key (DL-5754).
const LISTS: [words: string, rule: string, column: string][] = [
  ["customers.address.source", "customer_addresses_location_source_check", "location_source"],
  ["jobs.source", "jobs_order_source_check", "order_source"],
];

const dir = path.join(__dirname, "../../supabase/migrations");
const sql = readdirSync(dir)
  .sort()
  .map((f) => readFileSync(path.join(dir, f), "utf8"))
  .join("\n");

/** The values of the rule as the newest change left it. */
function valuesOf(rule: string, column: string): string[] {
  const last = [
    ...sql.matchAll(
      new RegExp(`add constraint ${rule}\\s+check \\(${column} in \\(([^)]*)\\)\\)`, "g"),
    ),
  ].at(-1);
  return [...(last?.[1] ?? "").matchAll(/'([^']+)'/g)].map((m) => m[1]!);
}

describe("every value the database takes has a text", () => {
  it.each(LISTS)("%s", (words, rule, column) => {
    const values = valuesOf(rule, column);
    expect(values.length).toBeGreaterThan(2);
    expect(values.filter((v) => textOr(`${words}.${v}`, "") === "")).toEqual([]);
  });
});
