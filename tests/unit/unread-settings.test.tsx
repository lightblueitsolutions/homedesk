import { beforeEach, expect, it, vi } from "vitest";
import type { ReactElement } from "react";
import { readFileSync } from "node:fs";
import { fakeDb, found, refused } from "./support/reads";

// A money setting that could not be read is never shown as "off" or empty: the page would offer to
// save that, and the company's own amounts would be gone.

const state = vi.hoisted(() => ({ db: null as unknown }));
vi.mock("server-only", () => ({}));
vi.mock("next/navigation", () => ({ notFound: vi.fn(), redirect: vi.fn() }));
vi.mock("@/core/auth/supabase", () => ({ userClient: async () => state.db }));
vi.mock("@/core/regional/server", () => ({
  getRegionalSettings: async () => null,
  getRegionCatalogue: async () => ({ countries: [], currencies: [], timeZones: [] }),
}));
vi.mock("@/modules/access/server/admin-data", () => ({
  loadCompanySettings: async () => ({}),
  loadSuperAdmins: async () => [],
}));
vi.mock("@/modules/settings/server/frame", () => ({
  requireSetting: async () => ({ kind: "staff", tenantId: "t1", isOwner: true, permissions: {} }),
  requireScreen: async () => ({ kind: "staff", tenantId: "t1", isOwner: true, permissions: {} }),
}));

import CalculatorSettingsPage from "@/app/(staff)/settings/incentive-calculator/page";
import CompanySettingsPage from "@/app/(staff)/settings/company/page";
import OfflineSettingsPage from "@/app/(staff)/settings/offline-mode/page";
import ReferralSettingsPage from "@/app/(staff)/settings/referrals/page";
import { loadBriefingSettings } from "@/modules/briefing/server/data";
import { loadSettings, loadSettingsToChange } from "@/modules/jobs/server/data";
import { loadRatingSettings } from "@/modules/messaging/server/data";
import { loadOrderMoneyRules } from "@/modules/money/server/data";
import { loadMaxMonths } from "@/modules/recurring/server/data";
import { loadVipAmount } from "@/modules/vouchers/server/data";

const referrals = async () =>
  ((await ReferralSettingsPage()) as ReactElement<{ settings: unknown }>).props.settings;

beforeEach(() => {
  state.db = fakeDb({ loyalty_settings: refused }).db;
});

it("the automatic VIP amount", async () => {
  await expect(loadVipAmount(fakeDb({ vip_settings: refused }).db, "t1")).rejects.toMatchObject({
    code: "42501",
  });
});

it("the alert for a day that is not closed, and the check of bill photos", async () => {
  await expect(
    loadOrderMoneyRules(fakeDb({ tenant_settings: refused }).db, "t1"),
  ).rejects.toMatchObject({ code: "42501" });
});

it("the referral rewards and the promoter pay", async () => {
  await expect(referrals()).rejects.toMatchObject({ code: "42501" });
  // A company that never saved them starts with the standard ones.
  state.db = fakeDb({ loyalty_settings: found(null) }).db;
  expect(await referrals()).toMatchObject({ is_referrals_on: false, promoter_pay_amount: null });
});

it("the rules for orders, and how long a recurring order may run", async () => {
  const { db } = fakeDb({ tenant_settings: refused });
  await expect(loadSettingsToChange(db, "t1")).rejects.toMatchObject({ code: "42501" });
  await expect(loadMaxMonths(db, "t1")).rejects.toMatchObject({ code: "42501" });
  // A page that only reads them, such as an order, still opens.
  expect(await loadSettings(db, "t1")).toMatchObject({ labelSingular: "Customer" });
  // A company that changed nothing has the standard ones.
  const fresh = fakeDb({ tenant_settings: found(null) }).db;
  expect(await loadSettingsToChange(fresh, "t1")).toMatchObject({
    autoCancelAt: "03:00:00",
    isAutoCloseOn: false,
  });
  expect(await loadMaxMonths(fresh, "t1")).toBe(12);
});

it("the two pages that change the rules for orders read them so", () => {
  for (const page of ["jobs/page.tsx", "workspaces/[id]/page.tsx"]) {
    const text = readFileSync(`src/app/(staff)/settings/${page}`, "utf8");
    expect(text).toContain("loadSettingsToChange(");
    expect(text).not.toContain("loadSettings(");
  }
});

it("the company's switches for the clock and for phone numbers", async () => {
  state.db = fakeDb({ tenant_settings: refused }).db;
  await expect(CompanySettingsPage()).rejects.toMatchObject({ code: "42501" });
  state.db = fakeDb({ tenant_settings: found({}) }).db;
  await expect(CompanySettingsPage()).resolves.toBeTruthy();
});

it("the switches for the calculator and for working without a connection", async () => {
  state.db = fakeDb({ tenant_settings: refused }).db;
  await expect(CalculatorSettingsPage()).rejects.toMatchObject({ code: "42501" });
  await expect(OfflineSettingsPage()).rejects.toMatchObject({ code: "42501" });
  state.db = fakeDb({ tenant_settings: found({}) }).db;
  await expect(CalculatorSettingsPage()).resolves.toBeTruthy();
  await expect(OfflineSettingsPage()).resolves.toBeTruthy();
});

it("the morning briefing", async () => {
  await expect(
    loadBriefingSettings(fakeDb({ tenant_settings: refused }).db, "t1"),
  ).rejects.toMatchObject({ code: "42501" });
  expect(await loadBriefingSettings(fakeDb().db, "t1")).toEqual({ isOn: true, at: "08:00" });
});

it.each(["tenant_settings", "staff_profiles", "rating_viewers", "branches"])(
  "the rules for ratings, when %s gives no answer",
  async (table) => {
    await expect(
      loadRatingSettings(fakeDb({ [table]: refused }).db, "t1", []),
    ).rejects.toMatchObject({ code: "42501" });
    expect(await loadRatingSettings(fakeDb().db, "t1", [])).toMatchObject({
      isRatingRequestSent: true,
      staff: [],
    });
  },
);
