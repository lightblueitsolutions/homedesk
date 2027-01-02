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
vi.mock("@/core/regional/server", () => ({ getRegionalSettings: async () => null }));
vi.mock("@/modules/settings/server/frame", () => ({
  requireScreen: async () => ({ kind: "staff", tenantId: "t1", isOwner: true, permissions: {} }),
}));

import ReferralSettingsPage from "@/app/(staff)/settings/referrals/page";
import { loadSettings, loadSettingsToChange } from "@/modules/jobs/server/data";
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
