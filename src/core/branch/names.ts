import type { PickerBranch } from "./BranchPicker";

interface BranchRow {
  id: string;
  name: string;
  is_active: boolean;
}

/**
 * The branches the top-bar picker lists, from the person's own staff row read with its company's
 * branches: only active ones they work in, by name. Anything missing gives an empty list, and the
 * picker is then not shown.
 */
export function pickerBranches(profile: unknown, branchIds: readonly string[]): PickerBranch[] {
  const company = (profile as { tenants?: { branches?: BranchRow[] | null } | null } | null)
    ?.tenants;
  return (company?.branches ?? [])
    .filter((b) => b.is_active && branchIds.includes(b.id))
    .map((b) => ({ id: b.id, name: b.name }))
    .sort((a, b) => a.name.localeCompare(b.name));
}
