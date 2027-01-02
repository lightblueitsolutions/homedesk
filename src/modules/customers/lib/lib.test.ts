import { describe, expect, it, vi } from "vitest";
import { mayOpenCustomersArea } from "./area";
import { formatPhone, isCompleteMobile, maskPhone, normalisePhone } from "./phone";
import { coordsFromMapLink, expandShortMapLink, isMapLink, isShortMapLink } from "./mapLink";
import {
  esc,
  buildErrorCsv,
  guessMapping,
  missingRequired,
  parseCsv,
  precheckRow,
  toImportRows,
} from "./csv";

describe("phone numbers", () => {
  it("stores a +country number, like the database", () => {
    expect(normalisePhone("+91 98470 12345")).toBe("+919847012345");
    expect(normalisePhone("098470-12345")).toBe("+919847012345");
    expect(normalisePhone("919847012345")).toBe("+919847012345");
    expect(normalisePhone("0091 9847012345")).toBe("+919847012345");
    expect(normalisePhone("(984) 701-2345")).toBe("+919847012345");
    expect(normalisePhone("+44 7911 123456")).toBe("+447911123456");
    expect(normalisePhone("   ")).toBeNull();
  });
  it("knows a complete mobile", () => {
    expect(isCompleteMobile("+919847012345")).toBe(true);
    expect(isCompleteMobile("+91984701234")).toBe(false);
    expect(isCompleteMobile("+911847012345")).toBe(false);
    expect(isCompleteMobile("9847012345")).toBe(false);
    expect(isCompleteMobile("+971501234567", "+971")).toBe(true);
  });
  it("masks and formats", () => {
    expect(maskPhone("+919847012345")).toBe("******2345");
    expect(formatPhone("+919847012345")).toBe("+91 98470 12345");
  });
});

describe("map links", () => {
  it("reads a WhatsApp location link", () => {
    expect(
      coordsFromMapLink("https://maps.google.com/maps?q=9.955123%2C76.259876&z=17&hl=en"),
    ).toEqual({
      latitude: 9.955123,
      longitude: 76.259876,
    });
  });
  it("reads a Google Maps place link (the pin, not the map centre)", () => {
    expect(
      coordsFromMapLink(
        "https://www.google.com/maps/place/X/@9.9612345,76.2712345,17z/data=!3d9.9612399!4d76.2712399",
      ),
    ).toEqual({ latitude: 9.96124, longitude: 76.27124 });
  });
  it("returns nothing for a link without coordinates", () => {
    expect(coordsFromMapLink("https://maps.app.goo.gl/abc123")).toBeNull();
    expect(coordsFromMapLink(null)).toBeNull();
  });
  it("follows a short link only to allow-listed map hosts", async () => {
    expect(isShortMapLink("https://maps.app.goo.gl/abc")).toBe(true);
    expect(isShortMapLink("https://evil.example/abc")).toBe(false);
    const good = vi.fn(async () => ({
      headers: new Headers({ location: "https://maps.google.com/?q=10.1,76.2" }),
    })) as unknown as typeof fetch;
    expect(await expandShortMapLink("https://maps.app.goo.gl/abc", good)).toBe(
      "https://maps.google.com/?q=10.1,76.2",
    );
    const bad = vi.fn(async () => ({
      headers: new Headers({ location: "http://169.254.169.254/latest" }),
    })) as unknown as typeof fetch;
    expect(await expandShortMapLink("https://maps.app.goo.gl/abc", bad)).toBeNull();
    const notShort = vi.fn() as unknown as typeof fetch;
    expect(await expandShortMapLink("https://evil.example/?q=1,2", notShort)).toBeNull();
    expect(notShort).not.toHaveBeenCalled();
    const offline = vi.fn(async () => {
      throw new Error("offline");
    }) as unknown as typeof fetch;
    expect(await expandShortMapLink("https://maps.app.goo.gl/abc", offline)).toBeNull();
  });
  it("checks every redirect against the same list, and opens nothing else (DL-5925)", async () => {
    const hops = (...to: string[]) => {
      const asked: string[] = [];
      const f = vi.fn(async (url: string) => {
        asked.push(url);
        const next = to.shift();
        return { headers: new Headers(next ? { location: next } : {}) };
      }) as unknown as typeof fetch;
      return { f, asked };
    };
    const start = "https://maps.app.goo.gl/abc";
    for (const bad of [
      "http://maps.google.com/?q=10.1,76.2", // not https
      "https://10.0.0.5/maps?q=1,2",
      "https://localhost/maps",
      "https://[::1]/maps",
      "https://maps.google.com@10.0.0.5/?q=1,2",
      "https://maps.google.com.evil.example/?q=1,2",
      "https://maps.google.com:8443/?q=1,2",
      "//169.254.169.254/latest",
      "file:///etc/passwd",
    ]) {
      const first = hops(bad);
      expect(await expandShortMapLink(start, first.f)).toBeNull();
      expect(first.asked).toEqual([start]);
      // Also when a good map address sends on to it.
      const second = hops("https://www.google.com/maps/place/x", bad);
      expect(await expandShortMapLink(start, second.f)).toBeNull();
      expect(second.asked).toEqual([start, "https://www.google.com/maps/place/x"]);
    }
    // An answer that is no address at all is a link that cannot be opened, not an error.
    const broken = hops("https://[not an address");
    expect(await expandShortMapLink(start, broken.f)).toBeNull();
    const round = hops(...Array<string>(9).fill(start));
    expect(await expandShortMapLink(start, round.f)).toBeNull();
    expect(round.asked).toHaveLength(5);
  });
  it("accepts Google Maps hosts only, the same rule as the database (S4)", () => {
    expect(isMapLink("https://www.google.com/maps/place/x/@9.98,76.28,17z")).toBe(true);
    expect(isMapLink("https://maps.google.co.in/?q=9.98,76.28")).toBe(true);
    expect(isMapLink("https://goo.gl/maps/abc")).toBe(true);
    expect(isMapLink("https://evil.example/maps?q=9.98,76.28")).toBe(false);
    expect(isMapLink("https://google.com.evil.example/maps")).toBe(false);
    expect(isMapLink("https://www.google.com/search?q=x")).toBe(false);
    expect(isMapLink("javascript:alert(1)")).toBe(false);
    // R3: only listed Google hosts, not any google.<letters>.
    expect(isMapLink("https://www.google.xyz/maps/place/x/@9.98,76.28,17z")).toBe(false);
    expect(isMapLink("https://maps.google.ru/?q=9.98,76.28")).toBe(false);
    expect(isMapLink("https://google.co.evil/maps?q=9.98,76.28")).toBe(false);
    expect(isMapLink("https://www.google.ae/maps/place/x/@25.2,55.27,17z")).toBe(true);
    expect(isMapLink("https://www.google.co.in/maps/@9.98,76.28,17z")).toBe(true);
  });
});

describe("CSV cells (S7)", () => {
  it("never lets a spreadsheet run a cell as a formula", () => {
    expect(esc('=HYPERLINK("http://x.example","Click")')).toBe(
      '"\'=HYPERLINK(""http://x.example"",""Click"")"',
    );
    expect(esc("@SUM(1)")).toBe("'@SUM(1)");
    expect(esc("+1")).toBe("'+1");
    expect(esc("-2")).toBe("'-2");
    expect(esc("\tx")).toBe("'\tx");
    expect(esc("Anita")).toBe("Anita");
    expect(esc("Rao, Anil")).toBe('"Rao, Anil"');
  });
});

describe("CSV import", () => {
  it("reads quoted fields, escaped quotes and line breaks", () => {
    const rows = parseCsv(
      '﻿mobile,name,address\r\n9847012345,"Rao, Anil","12 ""A"" Street\nKochi"\r\n\r\n',
    );
    expect(rows).toEqual([
      ["mobile", "name", "address"],
      ["9847012345", "Rao, Anil", '12 "A" Street\nKochi'],
    ]);
  });
  it("guesses the column mapping from the header", () => {
    const m = guessMapping(["Phone Number", "Full Name", "Pincode", "Remarks"]);
    expect(m.mobile).toBe(0);
    expect(m.name).toBe(1);
    expect(m.pin_code).toBe(2);
    expect(m.notes).toBe(3);
    expect(m.flags).toBe(-1);
    expect(missingRequired(guessMapping(["name"]))).toEqual(["mobile"]);
  });
  it("finds the 10 bad rows of a 1,000-row file and builds the error file", () => {
    const header = ["mobile", "name", "address", "pin_code"];
    const data: string[][] = [];
    for (let i = 0; i < 990; i += 1)
      data.push([String(9700000000 + i), `Person ${i}`, `House ${i}`, "682016"]);
    for (let i = 0; i < 5; i += 1) data.push(["12", `Bad mobile ${i}`, "", ""]);
    for (let i = 0; i < 3; i += 1) data.push([String(9600000000 + i), "", "", ""]);
    for (let i = 0; i < 2; i += 1) data.push([String(9500000000 + i), "No pin", "Somewhere", ""]);
    const rows = toImportRows(data, guessMapping(header));
    const errors = rows
      .map((r) => ({ line: r.line, message: precheckRow(r, "+91", "^[1-9][0-9]{5}$") }))
      .filter((e): e is { line: number; message: string } => e.message !== null);
    expect(errors).toHaveLength(10);
    expect(rows.length - errors.length).toBe(990);
    const csv = buildErrorCsv(header, data, errors, "Problem");
    expect(csv.trim().split("\r\n")).toHaveLength(11);
    expect(csv.split("\r\n")[1]).toBe("12,Bad mobile 0,,,invalidMobile");
  });
});

describe("directory last order words (DL-2204)", () => {
  it("counts calendar days in the company's time zone", async () => {
    const { formatLastOrder, initials } = await import("../components/format");
    const { bindFormats, FALLBACK_REGIONAL } = await import("@/core/regional/bound");
    const india = bindFormats(FALLBACK_REGIONAL);
    const now = new Date("2026-12-05T06:00:00+05:30");
    expect(formatLastOrder("2026-12-05T00:10:00+05:30", india, now)).toBe("Today");
    expect(formatLastOrder("2026-12-04T23:50:00+05:30", india, now)).toBe("Yesterday");
    expect(formatLastOrder("2026-12-02T10:00:00+05:30", india, now)).toBe("3 days ago");
    expect(formatLastOrder("2026-11-20T10:00:00+05:30", india, now)).toBe("20 Nov 2026");
    expect(formatLastOrder(null, india, now)).toBe("Never");
    expect(initials("  Meera   Krishnan Nair ")).toBe("MK");
  });
});

describe("who comes into the customers area", () => {
  const who = (...keys: string[]) => ({
    isOwner: false,
    permissions: Object.fromEntries(keys.map((k) => [k, "full"])),
  });
  it("lets in people who see customers, and people whose right is the flags screen alone", () => {
    expect(mayOpenCustomersArea({ isOwner: true, permissions: {} })).toBe(true);
    expect(mayOpenCustomersArea(who("customers.view"))).toBe(true);
    expect(mayOpenCustomersArea(who("settings.customer_flags.view"))).toBe(true);
    expect(mayOpenCustomersArea(who("settings.customer_flags.manage"))).toBe(true);
  });
  it("lets nobody else in", () => {
    expect(mayOpenCustomersArea(who())).toBe(false);
    expect(mayOpenCustomersArea(who("settings.stages.view", "jobs.view"))).toBe(false);
  });
});
