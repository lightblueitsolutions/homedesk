import { en } from "@/locales/en/index.generated";

// How the lists and columns of the full company download are called: the names of the database, in
// words a person reads, with the company's own word for a location and a customer.

export type OwnWords = Partial<
  Record<"branch" | "branches" | "customer" | "customers", string | null>
>;
const TEXT = en.companyExport as unknown as {
  list: Record<string, string>;
  column: Record<string, string>;
  word: Record<string, string>;
};

function plain(name: string, own: OwnWords): string {
  const text = name
    .split("_")
    .map((w) => own[w as keyof OwnWords] || TEXT.word[w] || w)
    .join(" ");
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/** "jobs" is "Orders", "job_stage_history" is "Order stage history". */
export const listName = (table: string, own: OwnWords = {}): string =>
  TEXT.list[table] ?? plain(table, own);

/**
 * The file each list stands in. A company's own word may hold a slash, or be the name of another
 * list: what a file cannot be called is left out, and a name that is taken gets a number.
 */
export function fileNames(tables: string[], own: OwnWords = {}): Map<string, string> {
  const taken = new Set<string>();
  return new Map(
    tables.map((table) => {
      const name = clean(listName(table, own)) || clean(listName(table));
      let free = name;
      for (let n = 2; taken.has(free.toLowerCase()); n++) free = `${name} (${n})`;
      taken.add(free.toLowerCase());
      return [table, free];
    }),
  );
}
// As the database does for the names of photos (app.company_export_clean).
const clean = (name: string) =>
  name
    .replace(/[\p{Cc}\\/:*?"<>|.]+/gu, " ")
    .slice(0, 80)
    .trim();

/**
 * "branch_id" is "Clinic ID", the name beside it is "Clinic", "is_urgent" is "Urgent". A number that
 * stands for a record says so: "created_by" is "Created by ID", the name beside it "Created by".
 */
export function columnName(column: string, own: OwnWords = {}, isId = false): string {
  const [name, beside] = column.split(":") as [string, string?];
  if (TEXT.column[name]) return TEXT.column[name];
  if (beside) return plain(name.replace(/_id$/, ""), own);
  return plain(isId && !/(^|_)id$/.test(name) ? `${name}_id` : name.replace(/^is_/, ""), own);
}
