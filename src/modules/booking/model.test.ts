import { describe, expect, it } from "vitest";
import {
  addDays,
  bookingErrorKey,
  cleanCode,
  cleanMobile,
  cleanRequest,
  ipBucket,
  isBookingCode,
  isSessionToken,
  todayIn,
} from "./model";

const KEY = "11111111-1111-4111-8111-111111111111";
const WS = "22222222-2222-4222-8222-222222222222";
const base = { request_key: KEY, workspace_id: WS, requested_on: "2030-01-02" };

describe("booking link shapes", () => {
  it("accepts link codes and session tokens of the right shape only", () => {
    expect(isBookingCode("a".repeat(43))).toBe(true);
    expect(isBookingCode("short")).toBe(false);
    expect(isBookingCode("bad code with spaces 123")).toBe(false);
    expect(isSessionToken("A_b-" + "c".repeat(39))).toBe(true);
    expect(isSessionToken("c".repeat(42))).toBe(false);
  });

  it("cleans a typed one-time code and mobile", () => {
    expect(cleanCode(" 123 456 ")).toBe("123456");
    expect(cleanCode("12345")).toBeNull();
    expect(cleanCode("12a456")).toBeNull();
    expect(cleanMobile("+91 98765-43210")).toBe("+919876543210");
    expect(cleanMobile("98765 43210")).toBe("9876543210");
    expect(cleanMobile("98765")).toBeNull();
    expect(cleanMobile("<script>")).toBeNull();
  });
});

describe("cleanRequest", () => {
  it("keeps only known fields of a new-address request", () => {
    const r = cleanRequest({
      ...base,
      name: " Asha ",
      notes: "",
      evil: "x",
      new_address: {
        address_text: "12 Rose Street",
        pin_code: "682001",
        latitude: 9.98,
        longitude: 76.29,
      },
    });
    expect(r).toEqual({
      ...base,
      slot_starts_at: null,
      name: "Asha",
      notes: null,
      new_address: {
        address_text: "12 Rose Street",
        landmark: null,
        pin_code: "682001",
        latitude: 9.98,
        longitude: 76.29,
      },
    });
  });

  it("takes a saved address by id", () => {
    expect(cleanRequest({ ...base, address_id: KEY })?.address_id).toBe(KEY);
    expect(cleanRequest({ ...base, address_id: "nope" })).toBeNull();
  });

  it("refuses bad shapes", () => {
    expect(cleanRequest(null)).toBeNull();
    expect(
      cleanRequest({ ...base, request_key: "x", new_address: { address_text: "12 Rose" } }),
    ).toBeNull();
    expect(
      cleanRequest({
        ...base,
        requested_on: "2030-02-30",
        new_address: { address_text: "12 Rose" },
      }),
    ).toBeNull();
    expect(cleanRequest({ ...base, new_address: { address_text: "abc" } })).toBeNull();
    expect(
      cleanRequest({
        ...base,
        new_address: { address_text: "12 Rose", latitude: 91, longitude: 1 },
      }),
    ).toBeNull();
    expect(
      cleanRequest({ ...base, new_address: { address_text: "12 Rose", latitude: 9 } }),
    ).toBeNull();
    expect(
      cleanRequest({ ...base, name: "x".repeat(101), new_address: { address_text: "12 Rose" } }),
    ).toBeNull();
    expect(
      cleanRequest({
        ...base,
        slot_starts_at: "not a time",
        new_address: { address_text: "12 Rose" },
      }),
    ).toBeNull();
  });
});

describe("helpers", () => {
  it("maps refusals to language keys", () => {
    expect(bookingErrorKey({ hint: "slot_full" })).toBe("slot_full");
    expect(bookingErrorKey({ hint: "x", code: "42501" })).toBe("not_allowed");
    expect(bookingErrorKey({ code: "22023" })).toBe("value_invalid");
    expect(bookingErrorKey(null)).toBe("failed");
  });
  it("counts days without time zone drift", () => {
    expect(addDays("2030-12-31", 1)).toBe("2031-01-01");
    expect(addDays("2030-03-01", -1)).toBe("2030-02-28");
    expect(todayIn("Asia/Kolkata", new Date("2030-01-01T20:00:00Z"))).toBe("2030-01-02");
  });
});

describe("ipBucket (review B2 of PR 71)", () => {
  it("keeps IPv4 as it is and groups IPv6 by its /64 block", () => {
    expect(ipBucket("203.0.113.7")).toBe("203.0.113.7");
    expect(ipBucket("::ffff:203.0.113.7")).toBe("203.0.113.7");
    expect(ipBucket("2001:db8:5:5::1")).toBe("2001:db8:5:5::/64");
    expect(ipBucket("2001:DB8:5:5:ffff:1:2:3")).toBe("2001:db8:5:5::/64");
    expect(ipBucket("2001:db8::1")).toBe("2001:db8:0:0::/64");
    expect(ipBucket("2001:0db8:0005:0006::1")).toBe("2001:db8:5:6::/64");
    expect(ipBucket(null)).toBe("unknown");
  });
});
