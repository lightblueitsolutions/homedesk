import type { NavGroup } from "./types";

/**
 * Merge menu groups that share an id, so several modules can add items under one group
 * (for example every settings screen under one Settings group). The first group seen
 * decides the label and the position; items keep the order they were registered in,
 * and an item id that appears twice is kept once.
 */
export function mergeNavGroups(groups: NavGroup[]): NavGroup[] {
  const merged = new Map<string, NavGroup>();
  for (const g of groups) {
    const existing = merged.get(g.id);
    if (!existing) {
      merged.set(g.id, { ...g, items: [...g.items] });
      continue;
    }
    const seen = new Set(existing.items.map((i) => i.id));
    for (const item of g.items) {
      if (!seen.has(item.id)) {
        seen.add(item.id);
        existing.items.push(item);
      }
    }
  }
  return [...merged.values()].filter((g) => g.items.length > 0);
}
