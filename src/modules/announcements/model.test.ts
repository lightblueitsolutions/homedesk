import { describe, expect, it } from "vitest";
import {
  audienceWords,
  bannerItems,
  errorKeysFrom,
  isUuid,
  parseAudience,
  parseMine,
  parseReadList,
  parseSent,
} from "./model";
import { isoToZoned } from "@/core/regional/days";

const mine = (over: Record<string, unknown> = {}) => ({
  id: "00000000-0000-4000-8000-000000000001",
  title: "Rota",
  message: "Read the new rota",
  must_acknowledge: false,
  show_from: "2026-11-23T05:00:00Z",
  show_until: "2026-11-30T05:00:00Z",
  is_showing: true,
  sender: "Demo Owner",
  read_at: null,
  is_acknowledged: false,
  ...over,
});

describe("announcement model", () => {
  it("turns the database's refusals into language keys", () => {
    expect(errorKeysFrom({ hint: "dates_invalid" })).toEqual(["dates_invalid"]);
    expect(errorKeysFrom({ hint: "branch_not_allowed", code: "42501" })).toEqual([
      "branch_not_allowed",
    ]);
    expect(errorKeysFrom({ hint: null, code: "42501" })).toEqual(["not_allowed"]);
    expect(errorKeysFrom({ hint: "something_else" })).toEqual(["failed"]);
    expect(errorKeysFrom(null)).toEqual(["failed"]);
  });

  it("reads what the database sends, and ignores anything that is not a list", () => {
    expect(parseMine(null)).toEqual([]);
    expect(parseMine("x")).toEqual([]);
    const [a] = parseMine([mine({ must_acknowledge: true, sender: null })]);
    expect(a).toMatchObject({
      title: "Rota",
      mustAcknowledge: true,
      sender: null,
      isShowing: true,
    });
    expect(parseSent([{ id: "x", title: "T", state: "bogus", recipients: "3" }])[0]).toMatchObject({
      state: "ended",
      recipients: 3,
    });
    expect(parseReadList(null)).toBeNull();
    expect(
      parseReadList({
        id: "a",
        title: "T",
        must_acknowledge: true,
        readers: [{ name: "Sam", read_at: null, is_acknowledged: false }],
      })?.readers,
    ).toEqual([{ name: "Sam", readAt: null, isAcknowledged: false }]);
    expect(parseAudience(null)).toBeNull();
    expect(
      parseAudience({ all_branches: true, branches: [{ id: "b", name: "Main" }], roles: [] }),
    ).toEqual({ allBranches: true, branches: [{ id: "b", name: "Main" }], roles: [] });
  });

  it("shows in the banner what is showing now and not yet read", () => {
    const list = parseMine([
      mine({ id: "a" }),
      mine({ id: "b", read_at: "2026-11-23T06:00:00Z" }),
      mine({ id: "c", is_showing: false }),
      mine({ id: "d", must_acknowledge: true }),
    ]);
    expect(bannerItems(list).map((x) => x.id)).toEqual(["a", "d"]);
  });

  it("says who it is for in a few words", () => {
    expect(audienceWords({ branchCount: 0, roleCount: 0 }).key).toBe(
      "announcements.audience.everyone",
    );
    expect(audienceWords({ branchCount: 2, roleCount: 0 }).key).toBe(
      "announcements.audience.branches",
    );
    expect(audienceWords({ branchCount: 0, roleCount: 1 }).key).toBe(
      "announcements.audience.roles",
    );
    expect(audienceWords({ branchCount: 2, roleCount: 1 }).key).toBe("announcements.audience.both");
  });

  it("checks an id's shape", () => {
    expect(isUuid("00000000-0000-4000-8000-000000000001")).toBe(true);
    expect(isUuid("nope")).toBe(false);
    expect(isUuid(null)).toBe(false);
  });

  it("writes a date-time field's text in the company's own time zone", () => {
    expect(isoToZoned("2026-11-23T18:30:00Z", "Asia/Kolkata")).toBe("2026-11-24T00:00");
  });
});
