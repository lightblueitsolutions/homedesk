import { beforeEach, expect, it, vi } from "vitest";
import type { ReactElement } from "react";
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
import { loadOrderMoneyRules } from "@/modules/money/server/data";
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
