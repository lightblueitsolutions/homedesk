import type { PickerBranch } from "./BranchPicker";

interface BranchRow {
  id: string;
  name: string;
  short_name?: string | null;
  is_active: boolean;
}

/** The longest short name (standard 3.3). */
export const SHORT_NAME_MAX = 15;
/** The short name a location starts with: the first 15 characters of its name. */
export const shortNameFrom = (name: string): string => name.trim().slice(0, SHORT_NAME_MAX).trim();
/**
 * What a location is called where space is tight: its short name, or the start of its name when it
 * was saved before there were short names. The database's app.branch_short_name says the same.
 */
export const shortNameOf = (b: { name: string; short_name?: string | null }): string =>
  b.short_name || shortNameFrom(b.name);

/**
 * The branches the top-bar picker lists by their short names, from the person's own staff row read with its company's
 * branches: only active ones they work in, by name. Anything missing gives an empty list, and the
 * picker is then not shown.
 */
export function pickerBranches(profile: unknown, branchIds: readonly string[]): PickerBranch[] {
  const company = (profile as { tenants?: { branches?: BranchRow[] | null } | null } | null)
    ?.tenants;
  return (company?.branches ?? [])
    .filter((b) => b.is_active && branchIds.includes(b.id))
    .map((b) => ({ id: b.id, name: shortNameOf(b) }))
    .sort((a, b) => a.name.localeCompare(b.name));
}
