import { describe, expect, it } from "vitest";
import { isSuspendedCompanySession, suspendedMayOpen } from "./suspended-gate";

const suspended = {
  status: "ended",
  ended_reason: "company_paused",
  company_status: "suspended",
  kind: "staff",
};

describe("suspended company gate (standard 6.1 section 2.6)", () => {
  it("knows a staff session ended only by a suspended subscription", () => {
    expect(isSuspendedCompanySession(suspended)).toBe(true);
  });

  it("leaves every other ended session to the normal sign-out", () => {
    expect(isSuspendedCompanySession({ ...suspended, status: "live" })).toBe(false);
    expect(isSuspendedCompanySession({ ...suspended, ended_reason: "signed_out" })).toBe(false);
    expect(isSuspendedCompanySession({ ...suspended, company_status: "removed" })).toBe(false);
    expect(
      isSuspendedCompanySession({ ...suspended, company_status: "scheduled_for_removal" }),
    ).toBe(false);
    expect(isSuspendedCompanySession({ ...suspended, kind: "platform" })).toBe(false);
  });

  it("opens only the page and Sign out", () => {
    expect(suspendedMayOpen("/suspended")).toBe(true);
    expect(suspendedMayOpen("/api/auth/sign-out")).toBe(true);
    for (const p of [
      "/",
      "/settings/subscription",
      "/suspended/x",
      "/api/auth/heartbeat",
      "/export",
    ])
      expect(suspendedMayOpen(p)).toBe(false);
  });
});
