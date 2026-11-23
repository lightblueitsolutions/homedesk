import { describe, expect, it } from "vitest";
import { mergeNavGroups } from "@/core/nav/merge";
import type { NavGroup } from "@/core/nav/types";

const item = (id: string) => ({ id, labelKey: `x.${id}`, href: `/${id}`, icon: "grid" });
const group = (id: string, ...items: string[]): NavGroup => ({
  id,
  labelKey: `x.group.${id}`,
  items: items.map(item),
});

describe("mergeNavGroups", () => {
  it("puts items from several modules under one group, in registration order", () => {
    const out = mergeNavGroups([
      group("settings", "stages"),
      group("home", "h"),
      group("settings", "payment-modes"),
    ]);
    expect(out.map((g) => g.id)).toEqual(["settings", "home"]);
    expect(out[0]!.items.map((i) => i.id)).toEqual(["stages", "payment-modes"]);
  });
  it("keeps the first label and drops a repeated item id", () => {
    const a = group("settings", "a");
    const b = { ...group("settings", "a", "b"), labelKey: "x.other" };
    const out = mergeNavGroups([a, b]);
    expect(out).toHaveLength(1);
    expect(out[0]!.labelKey).toBe("x.group.settings");
    expect(out[0]!.items.map((i) => i.id)).toEqual(["a", "b"]);
  });
  it("does not change the groups it was given", () => {
    const a = group("settings", "a");
    mergeNavGroups([a, group("settings", "b")]);
    expect(a.items).toHaveLength(1);
  });
  it("hides groups with no items", () => {
    expect(mergeNavGroups([group("empty")])).toEqual([]);
  });
});
