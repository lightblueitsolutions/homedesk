import { describe, expect, it } from "vitest";
import field from "@/locales/en/field.json";
import {
  driverOf,
  FIELD_ERROR_KEYS,
  fieldErrorKey,
  isTrackingCode,
  mainAction,
  mapsUrl,
  jobMapsUrl,
  routeOf,
  shouldSendPoint,
  telUrl,
  trackingMessage,
  whatsappUrl,
  type FieldCard,
  type FieldJobData,
} from "./model";
import { fieldPayload } from "./server/validate";

const card = (over: Partial<FieldCard>): FieldCard => ({
  id: "1",
  job_number: "LS-000001",
  workspace: "Lab",
  workspace_type: "service",
  stage_name: "Dispatched",
  stage_tag: "dispatched",
  stage_colour: "purple",
  requested_on: "2026-11-23",
  requested_window: null,
  needs_text: "x",
  customer_name: "A",
  address_text: "5 Road",
  landmark: null,
  latitude: null,
  longitude: null,
  trip_id: null,
  is_dispatched: true,
  entered_at: "2026-11-22T10:00:00Z",
  stage_changed_at: "2026-11-22T10:00:00Z",
  ...over,
});

describe("route on the phone (Ibrahim)", () => {
  const params = (url: string) => new URL(url).searchParams;
  const stopsIn = (url: string) =>
    [params(url).get("waypoints"), params(url).get("destination")]
      .filter(Boolean)
      .join("|")
      .split("|");
  const at = (i: number) => card({ id: `c${i}`, latitude: i, longitude: i });

  it("goes through every job in order, coordinates first, address words otherwise", () => {
    const { parts } = routeOf([
      card({ latitude: 9.95, longitude: 76.27 }),
      card({ address_text: "7 Field Road" }),
      card({ latitude: 9.97, longitude: 76.29 }),
    ]);
    expect(parts).toHaveLength(1);
    expect(parts[0]!.url.startsWith("https://www.google.com/maps/dir/?")).toBe(true);
    expect(stopsIn(parts[0]!.url)).toEqual(["9.95,76.27", "7 Field Road", "9.97,76.29"]);
  });
  it("never drives to the middle of a pin code area: the address words go in instead", () => {
    const { parts } = routeOf([
      card({ latitude: 9.95, longitude: 76.27, location_source: "customer_link" }),
      card({
        address_text: "7 Field Road",
        pin_code: "682020",
        latitude: 9.9667,
        longitude: 76.2427,
        location_source: "pincode_centre",
      }),
    ]);
    expect(stopsIn(parts[0]!.url)).toEqual(["9.95,76.27", "7 Field Road, 682020"]);
  });
  // DL-6219: a phone's browser takes 3 places on the way and the last one. More were lost silently.
  it("gives a long route in parts of 4 stops, and no stop is lost", () => {
    const { parts, stopNumber } = routeOf(Array.from({ length: 14 }, (_, i) => at(i + 1)));
    expect(parts.map((p) => [p.from, p.to])).toEqual([
      [1, 4],
      [5, 8],
      [9, 12],
      [13, 14],
    ]);
    expect(parts.flatMap((p) => stopsIn(p.url))).toEqual(
      Array.from({ length: 14 }, (_, i) => `${i + 1},${i + 1}`),
    );
    expect(stopNumber).toMatchObject({ c1: 1, c14: 14 });
    expect(routeOf([1, 2, 3, 4].map(at)).parts).toHaveLength(1);
  });
  it("keeps every link short enough for Google Maps, with every stop in one of them", () => {
    const words = "റോസ് വില്ല, ഫ്ലാറ്റ് നാല്, പള്ളി റോഡ്, കൊച്ചി നഗരം കേരളം ".repeat(2).trim();
    const { parts } = routeOf(Array.from({ length: 6 }, () => card({ address_text: words })));
    for (const p of parts) expect(p.url.length).toBeLessThanOrEqual(2048);
    expect(parts.flatMap((p) => stopsIn(p.url))).toHaveLength(6);
    expect(parts.at(-1)!.to).toBe(6);
  });
  it("shortens one address that alone is too long from its start: the place and pin code stay", () => {
    const { parts } = routeOf([
      card({ address_text: "റോസ് വില്ല ".repeat(60).trim() + ", Kochi", pin_code: "682020" }),
    ]);
    expect(parts[0]!.url.length).toBeLessThanOrEqual(2048);
    expect(params(parts[0]!.url).get("destination")).toMatch(/Kochi, 682020$/);
  });
  it("an address is always one stop", () => {
    const { parts } = routeOf([card({ address_text: "Flat 4 | Rose\nVilla" }), card({})]);
    expect(params(parts[0]!.url).get("waypoints")).toBe("Flat 4 Rose Villa");
  });
  it("gives no number to a job without an address, and no route when none has one", () => {
    const none = card({ id: "none", address_text: null });
    expect(routeOf([at(1), none, at(2)]).stopNumber).toEqual({ c1: 1, c2: 2 });
    expect(routeOf([none]).parts).toEqual([]);
    expect(routeOf([]).parts).toEqual([]);
  });
});

describe("links", () => {
  it("opens one address in maps by its position, else its words", () => {
    expect(
      mapsUrl({
        address_text: "a",
        landmark: null,
        pin_code: "682020",
        map_link: null,
        latitude: 9.9,
        longitude: 76.2,
      }),
    ).toContain("query=9.9%2C76.2");
    expect(
      mapsUrl({
        address_text: "5 Road",
        landmark: null,
        pin_code: "682020",
        map_link: null,
        latitude: null,
        longitude: null,
      }),
    ).toContain("5%20Road%2C%20682020");
    expect(mapsUrl(null)).toBeNull();
    // A link given at first entry still reaches the driver when there is no address (review S2).
    const link = "https://maps.app.goo.gl/abc";
    expect(jobMapsUrl(null, link)).toBe(link);
    expect(jobMapsUrl(null, null)).toBeNull();
    // The middle of a pin code area is no exact place: the customer's own link comes before it.
    const centre = {
      address_text: "1 A Road",
      landmark: null,
      pin_code: "682001",
      map_link: null,
      latitude: 9.9667,
      longitude: 76.2427,
      location_source: "pincode_centre",
    };
    expect(jobMapsUrl(centre, link)).toBe(link);
    // Without a link the words of the address find the door; the middle of the area never does.
    expect(jobMapsUrl(centre, null)).toContain("1%20A%20Road%2C%20682001");
    expect(jobMapsUrl(centre, null)).not.toContain("9.9667");
    expect(mapsUrl({ ...centre, map_link: link })).toBe(link);
    expect(jobMapsUrl({ ...centre, location_source: "customer_link" }, link)).toContain("9.9667");
  });
  it("builds wa.me and tel links from digits only", () => {
    expect(whatsappUrl("+91 98111 00001", "Hi there")).toBe(
      "https://wa.me/919811100001?text=Hi%20there",
    );
    expect(whatsappUrl("123", null)).toBeNull();
    expect(telUrl("+91", "9811100001")).toBe("tel:+919811100001");
    expect(telUrl("+91", null)).toBeNull();
  });
  it("puts the tracking link into the template", () => {
    expect(trackingMessage("Follow here: {tracking link}", "https://x/t/abc", "f")).toBe(
      "Follow here: https://x/t/abc",
    );
    expect(trackingMessage("No placeholder", "L", "f")).toBe("No placeholder L");
    expect(trackingMessage(null, "L", "Track: {tracking link}")).toBe("Track: L");
  });
  it("accepts only well-formed tracking codes", () => {
    expect(isTrackingCode("A".repeat(32))).toBe(true);
    expect(isTrackingCode("short")).toBe(false);
    expect(isTrackingCode("../../etc/passwd/aaaaaaaaaaaaaaaa")).toBe(false);
  });
});

describe("location sending (assumption 01-12)", () => {
  const at = (s: number, lat = 9.95) => ({ latitude: lat, longitude: 76.27, at: s * 1000 });
  it("sends the first point at once", () => expect(shouldSendPoint(null, at(0))).toBe(true));
  it("every 20 seconds while moving", () => {
    expect(shouldSendPoint(at(0), at(19, 9.96))).toBe(false);
    expect(shouldSendPoint(at(0), at(20, 9.96))).toBe(true);
  });
  it("every 60 seconds when still", () => {
    expect(shouldSendPoint(at(0), at(30))).toBe(false);
    expect(shouldSendPoint(at(0), at(60))).toBe(true);
  });
});

describe("one main action per screen", () => {
  const job = (can: Partial<FieldJobData["can"]>, open = true) =>
    ({
      is_open: open,
      can: {
        start: false,
        complete: false,
        add_proof: false,
        send_link: false,
        record_location: false,
        ...can,
      },
    }) as FieldJobData;
  it("Start first, then Complete, nothing when closed", () => {
    expect(mainAction(job({ start: true, complete: true }))).toBe("start");
    expect(mainAction(job({ complete: true }))).toBe("complete");
    expect(mainAction(job({}))).toBeNull();
    expect(mainAction(job({ complete: true }, false))).toBeNull();
  });
});

describe("error keys", () => {
  it("every rule key has words in the language file", () => {
    for (const k of [...FIELD_ERROR_KEYS, "failed", "offline"])
      expect((field.errors as Record<string, string>)[k], k).toBeTruthy();
  });
  it("says who enters a missing bill, for the office and the field alike", () => {
    expect(field.errors.bill_missing).toMatch(/office enters it/i);
  });
  it("takes the first known key of a list and falls back to failed", () => {
    expect(fieldErrorKey("unknown,proof_needed")).toBe("proof_needed");
    expect(fieldErrorKey(undefined)).toBe("failed");
  });

  it("names the external driver's cash limit so dispatch can offer the manager's allow step", () =>
    expect(fieldErrorKey("driver_cash_limit")).toBe("driver_cash_limit"));
});

describe("what the server accepts from a screen", () => {
  const id = "d1c00000-0000-4000-8000-000000000006";
  it("passes a new outside driver on as typed", () => {
    const job = "00000000-0000-4000-8000-000000000001";
    const typed = { jobId: job, name: "Suresh", phone: "+919847012345", vehicleNumber: "KL 07" };
    expect(fieldPayload("add_driver", typed)).toEqual({
      job_id: job,
      name: "Suresh",
      phone: "+919847012345",
      vehicle_number: "KL 07",
    });
    expect(fieldPayload("add_driver", { ...typed, name: "x".repeat(121) })).toBeNull();
    expect(fieldPayload("add_driver", { ...typed, jobId: "x" })).toBeNull();
  });

  it("reads the driver a refusal names, and nothing else", () => {
    const driver = {
      id: "00000000-0000-4000-8000-000000000009",
      name: "Ravi",
      vehicle_number: "KL 07 AB 1234",
    };
    expect(driverOf({ details: JSON.stringify({ driver }) })).toEqual(driver);
    for (const details of [null, "", "Key (phone)=(x) exists.", '{"driver":{}}', '{"driver"'])
      expect(driverOf({ details })).toBeNull();
  });

  it("location: real coordinates only, rounded", () => {
    expect(
      fieldPayload("location", { latitude: 9.1234567, longitude: 76.1, accuracy_m: 12.4 }),
    ).toMatchObject({
      latitude: 9.123457,
      accuracy_m: 12,
    });
    expect(fieldPayload("location", { latitude: 95, longitude: 1 })).toBeNull();
    expect(fieldPayload("location", { latitude: "x", longitude: 1 })).toBeNull();
  });
  it("history switches: a real on or off only, no job id", () => {
    expect(fieldPayload("consent", { on: false })).toEqual({ consent: false });
    expect(fieldPayload("consent", { on: "no" })).toBeNull();
    expect(fieldPayload("history_setting", { on: true })).toEqual({ keep: true });
    expect(fieldPayload("history_setting", {})).toBeNull();
  });
  it("job actions need a job id", () => {
    expect(fieldPayload("start", { jobId: "nope" })).toBeNull();
    expect(fieldPayload("start", { jobId: id })).toEqual({ job_id: id });
    expect(fieldPayload("start", { jobId: id, clashReason: "Van back soon" })).toEqual({
      job_id: id,
      clash_reason: "Van back soon",
    });
    expect(fieldPayload("start", { jobId: id, clashReason: "x".repeat(301) })).toBeNull();
    expect(fieldPayload("complete", { jobId: id, proofNote: "x".repeat(1001) })).toBeNull();
  });
  it("dispatch: ids only, team of at most 20", () => {
    expect(fieldPayload("dispatch", { jobId: id, dispatch: { assignedStaffId: "x" } })).toBeNull();
    expect(
      fieldPayload("dispatch", {
        jobId: id,
        dispatch: { accompanyingStaffIds: Array(21).fill(id) },
      }),
    ).toBeNull();
    expect(
      fieldPayload("dispatch", {
        jobId: id,
        dispatch: { assignedStaffId: id, transportOptionId: id },
      }),
    ).toMatchObject({
      move: true,
      dispatch: { assigned_staff_id: id, transport_option_id: id, accompanying_staff_ids: [] },
    });
  });
});
