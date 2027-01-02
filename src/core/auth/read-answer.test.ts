import { beforeEach, describe, expect, it, vi } from "vitest";
import { renderToStaticMarkup } from "react-dom/server";
import { t } from "@/core/i18n";

const rpc = vi.fn();
vi.mock("server-only", () => ({}));
vi.mock("next/navigation", () => ({ redirect: vi.fn(), notFound: vi.fn() }));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc }),
  userClient: async () => ({ rpc }),
}));
vi.mock("@/core/auth/access", () => {
  const me = { kind: "staff", tenantId: "t", branchIds: [], permissions: {}, isOwner: true };
  return { getAccess: async () => me, requireStaff: async () => me, can: () => true };
});
vi.mock("@/modules/money/server/data", () => ({
  loadMoneySettings: async () => ({ currency: "INR", timeZone: "Asia/Kolkata" }),
  loadMoneyBranches: async () => [{ id: "b", name: "B", can_receive: true }],
  todayIn: () => "2026-12-27",
}));

const { readAnswer } = await import("./link-read");
const { findPeople } = await import("@/modules/reports/server/actions");
const { findReferrer } = await import("@/app/(staff)/referrals/actions");
const pages: [string, () => Promise<{ default: () => Promise<unknown> }>][] = [
  ["driver pay", () => import("@/app/(field)/field/driver-pay/page")],
  ["earnings on the phone", () => import("@/app/(field)/field/earnings/page")],
  ["my earnings", () => import("@/app/(staff)/earnings/mine/page")],
  ["receive cash", () => import("@/app/(staff)/money/receive/page")],
  ["desk statement", () => import("@/app/(staff)/money/statement/page")],
];

describe("a read that failed is never shown as a fact (DL-6235)", () => {
  beforeEach(() => rpc.mockReset());

  it("tells a refusal from no answer", () => {
    expect(readAnswer("x", { data: null, error: { code: "42501" } })).toBeNull();
    expect(readAnswer("x", { data: null, error: { code: "P0002" } })).toBeNull();
    expect(readAnswer("x", { data: null, error: null })).toBeNull();
    expect(readAnswer("x", { data: 0, error: null })).toBe(0);
    expect(() => readAnswer("x", { data: null, error: {} })).toThrow("x could not be read");
  });

  it.each(pages)("the page of %s stops and says so", async (_name, load) => {
    rpc.mockResolvedValue({ data: null, error: { code: "57014" } });
    const page = (await load()).default;
    await expect(page()).rejects.toThrow("could not be read 57014");
  });

  it("cash on the phone says that it could not be read, and shows no amount", async () => {
    rpc.mockResolvedValue({ data: null, error: { code: "57014" } });
    const page = await (await import("@/app/(field)/field/cash/page")).default();
    const html = renderToStaticMarkup(page);
    expect(html).toContain(t("money.due.failed"));
    expect(html.replace(/<[^>]*>/g, "")).not.toMatch(/\d/);
  });

  it("a search that failed is not a search that found nobody", async () => {
    rpc.mockResolvedValue({ data: null, error: { code: "57014" } });
    await expect(findPeople("asha")).rejects.toThrow("could not be read");
    await expect(findReferrer("9847012345")).rejects.toThrow("could not be read");
    rpc.mockResolvedValue({ data: null, error: null });
    expect(await findPeople("asha")).toEqual([]);
    expect(await findReferrer("9847012345")).toEqual([]);
  });
});
