import { describe, expect, it } from "vitest";
import { t } from "./index";
import {
  NEUTRAL_WORDS,
  articleFor,
  currentWords,
  parseWords,
  setBrowserWords,
  withWords,
  wordVars,
} from "./words";

describe("company words (standard 3.2)", () => {
  it("makes capitalised and lower-case forms, keeping acronyms", () => {
    expect(wordVars({ branch: "Store", branches: "Stores", head: "Store Manager" })).toEqual({
      Loc: "Store",
      loc: "store",
      aLoc: "a store",
      ALoc: "A store",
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

describe("a or an before the company's word", () => {
  it("follows the sound of common words and initials", () => {
    expect(articleFor("Outlet")).toBe("an");
    expect(articleFor("Office")).toBe("an");
    expect(articleFor("Unit")).toBe("a");
    expect(articleFor("Store")).toBe("a");
    expect(articleFor("HQ")).toBe("an");
    expect(articleFor("Location")).toBe("a");
    expect(wordVars({ branch: "Outlet", branches: "Outlets", head: "Outlet head" }).aLoc).toBe(
      "an outlet",
    );
    expect(wordVars({ branch: "Unit", branches: "Units", head: "Unit head" }).ALoc).toBe("A unit");
  });
});

describe("withWords", () => {
  it("gives the words only while the call runs", () => {
    const store = { branch: "Store", branches: "Stores", head: "Store manager" };
    expect(withWords(store, () => currentWords().branch)).toBe("Store");
    expect(currentWords().branch).not.toBe("Store");
  });
  it("refuses a function that returns a promise", () => {
    const store = { branch: "Store", branches: "Stores", head: "Store manager" };
    expect(() => withWords(store, () => Promise.resolve(1))).toThrow();
  });
});

describe("initials", () => {
  it("reads short capitals letter by letter, longer ones as words", () => {
    expect(articleFor("STORE")).toBe("a");
    expect(articleFor("MLP")).toBe("an");
    expect(articleFor("HQ Office")).toBe("an");
  });
});
