import { describe, expect, it } from "vitest";
import { t } from "./index";
import { NEUTRAL_WORDS, parseWords, setBrowserWords, wordVars } from "./words";

describe("company words (standard 3.2)", () => {
  it("makes capitalised and lower-case forms, keeping acronyms", () => {
    expect(wordVars({ branch: "Store", branches: "Stores", head: "Store Manager" })).toEqual({
      Loc: "Store",
      loc: "store",
      Locs: "Stores",
      locs: "stores",
      LocHead: "Store Manager",
      locHead: "store manager",
    });
    expect(wordVars({ branch: "HQ", branches: "HQs", head: "HQ lead" }).loc).toBe("HQ");
  });

  it("refuses incomplete words", () => {
    expect(parseWords({ branch: "Site", branches: "Sites" })).toBeNull();
    expect(parseWords(null)).toBeNull();
    expect(parseWords({ branch: "Site", branches: "Sites", head: "Site Lead" })).toEqual({
      branch: "Site",
      branches: "Sites",
      head: "Site Lead",
    });
  });

  it("t() fills the company's word by itself and keeps the caller's own values", () => {
    setBrowserWords({ branch: "Outlet", branches: "Outlets", head: "Outlet head" });
    expect(t("access.admin.branches.add")).toBe("Add outlet");
    expect(t("access.admin.branches.title")).toBe("Outlets");
    expect(t("jobs.slip.branch", { branch: "Demo East" })).toBe("From Demo East");
    expect(t("announcements.audience.branches", { branches: 3 })).toBe("3 outlets");
    expect(t("access.admin.branches.add", wordVars(NEUTRAL_WORDS))).toBe("Add location");
  });
});
