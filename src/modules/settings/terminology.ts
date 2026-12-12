/**
 * The company's words (standard 6.1 §3.7, §8.7, Ibrahim's answer 2): the keys HomeDesk lets a
 * company rename, in Terminology screen order, with the standard's default for each. A company
 * renames words; it never adds or removes keys (§8.7). Stored in tenant_settings.
 */
export interface TermWords {
  branch_label_singular: string;
  branch_label_plural: string;
  branch_head_label: string;
  customer_label_singular: string;
  customer_label_plural: string;
  front_desk_label: string;
}

export const TERM_KEYS = [
  "branch_label_singular",
  "branch_label_plural",
  "branch_head_label",
  "customer_label_singular",
  "customer_label_plural",
  "front_desk_label",
] as const satisfies readonly (keyof TermWords)[];

/** One row of the screen: a noun with its one/many columns (many is absent for single words). */
export interface TermRow {
  id: "location" | "head" | "customer" | "desk";
  one: keyof TermWords;
  many?: keyof TermWords;
}

export const TERM_ROWS: readonly TermRow[] = [
  { id: "location", one: "branch_label_singular", many: "branch_label_plural" },
  { id: "head", one: "branch_head_label" },
  { id: "customer", one: "customer_label_singular", many: "customer_label_plural" },
  { id: "desk", one: "front_desk_label" },
];

/** The standard's default words (§3.2 Location, §3.3 Location Head); Reset puts these back. */
export const TERM_DEFAULTS: TermWords = {
  branch_label_singular: "Location",
  branch_label_plural: "Locations",
  branch_head_label: "Location head",
  customer_label_singular: "Customer",
  customer_label_plural: "Customers",
  front_desk_label: "Front desk",
};

/** True when every word is 2 to 40 characters and the location word is not "Brand" (§3.2). */
export function termProblems(w: TermWords): (keyof TermWords)[] {
  const bad: (keyof TermWords)[] = [];
  for (const k of TERM_KEYS) {
    const v = w[k].trim();
    if (v.length < 2 || v.length > 40) bad.push(k);
    else if ((k === "branch_label_singular" || k === "branch_label_plural") && /^brands?$/i.test(v))
      bad.push(k);
  }
  return bad;
}
