import { describe, expect, it } from "vitest";
import {
  MAX_POINTS,
  isDriverAppAgent,
  isDriverAppPath,
  passFromHeader,
  permissionStep,
  uploadPoints,
} from "./model";

const ID = "0b5a0a7e-8d1c-4c4a-9d8e-0f1a2b3c4d5e";
const pass = `${"a".repeat(80)}.${"b".repeat(43)}`;

describe("driver app model", () => {
  it("knows the app from its browser identity", () => {
    expect(isDriverAppAgent("Mozilla/5.0 (Linux; Android 15) HomeDeskDriverApp/1.0")).toBe(true);
    expect(isDriverAppAgent("Mozilla/5.0 (Linux; Android 15) Chrome/140")).toBe(false);
    expect(isDriverAppAgent(null)).toBe(false);
  });

  it("reads only a well-formed pass", () => {
    expect(passFromHeader(`Bearer ${pass}`)).toBe(pass);
    expect(passFromHeader(pass)).toBeNull();
    expect(passFromHeader("Bearer abc")).toBeNull();
    expect(passFromHeader(`Bearer ${pass}x`)).toBeNull();
    expect(passFromHeader(null)).toBeNull();
  });

  it("cleans points and refuses a wrong shape", () => {
    const ok = uploadPoints({
      points: [
        {
          id: ID.toUpperCase(),
          latitude: 9.1234567,
          longitude: 76.1,
          accuracy_m: 12.6,
          recorded_at: "2026-12-13T10:00:00+05:30",
        },
      ],
    });
    expect(ok).toEqual([
      {
        id: ID,
        latitude: 9.123457,
        longitude: 76.1,
        accuracy_m: 13,
        recorded_at: "2026-12-13T04:30:00.000Z",
      },
    ]);
    expect(uploadPoints({ points: [] })).toEqual([]);
    expect(uploadPoints(null)).toBeNull();
    expect(uploadPoints({ points: "x" })).toBeNull();
    expect(
      uploadPoints({ points: [{ id: "x", latitude: 1, longitude: 1, recorded_at: "2026-12-13" }] }),
    ).toBeNull();
    expect(
      uploadPoints({
        points: [{ id: ID, latitude: "a", longitude: 1, recorded_at: "2026-12-13" }],
      }),
    ).toBeNull();
    expect(
      uploadPoints({ points: [{ id: ID, latitude: 1, longitude: 1, recorded_at: "soon" }] }),
    ).toBeNull();
    const many = Array.from({ length: MAX_POINTS + 1 }, () => ({
      id: ID,
      latitude: 1,
      longitude: 1,
      recorded_at: "2026-12-13T00:00:00Z",
    }));
    expect(uploadPoints({ points: many })).toBeNull();
  });

  it("opens only the driver screens inside the app", () => {
    expect(isDriverAppPath("/field")).toBe(true);
    expect(isDriverAppPath("/field/jobs/123")).toBe(true);
    expect(isDriverAppPath("/field/location-permission")).toBe(true);
    expect(isDriverAppPath("/sign-in")).toBe(true);
    expect(isDriverAppPath("/privacy")).toBe(true);
    expect(isDriverAppPath("/me")).toBe(true);
    expect(isDriverAppPath(`/jobs/${ID}`)).toBe(true);
    expect(isDriverAppPath("/jobs")).toBe(false);
    expect(isDriverAppPath("/")).toBe(false);
    expect(isDriverAppPath("/money")).toBe(false);
    expect(isDriverAppPath("/settings/location")).toBe(false);
    expect(isDriverAppPath("/fieldwork")).toBe(false);
  });

  it("walks the permission steps", () => {
    expect(permissionStep("unknown")).toBe("explain");
    expect(permissionStep("while_using")).toBe("background");
    expect(permissionStep("denied")).toBe("settings");
    expect(permissionStep("always")).toBe("done");
  });
});
