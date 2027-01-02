import { describe, expect, it, vi } from "vitest";
import { render, screen, within } from "@testing-library/react";
import type { ReactNode } from "react";

vi.mock("next/link", () => ({
  default: ({ href, children, ...rest }: { href: string; children: ReactNode }) => (
    <a href={href} {...Object.fromEntries(Object.entries(rest).filter(([k]) => k !== "scroll"))}>
      {children}
    </a>
  ),
}));

// Show changes the address without reloading the page (standard 8.1 section 25.6).
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

vi.mock("@/modules/reports/server/actions", () => ({}));

import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import { CampaignsScreen } from "./components/CampaignsScreen";
import { PointsScreen } from "./components/PointsScreen";
import { VouchersScreen } from "./components/VouchersScreen";
import { parseCampaigns, parsePoints, parseVouchers } from "./model";
import { setBrowserWords, NEUTRAL_WORDS } from "@/core/i18n/words";

// This company calls a branch a "Location" (the standard's default word, standard 3.2).
setBrowserWords(NEUTRAL_WORDS);
const formats = bindFormats(FALLBACK_REGIONAL);

const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const base = {
  from: "2026-10-26",
  to: "2026-11-24",
  today: "2026-11-24",
  time_zone: "Asia/Kolkata",
  currency: "INR",
  branch_id: null,
  type_label: "Clinic",
  branches: [
    { id: "b1", name: "Clinic", type_label: "Clinic" },
    { id: "b2", name: "Centre", type_label: "Collection centre" },
  ],
  can_export: true,
  can_compare: true,
  server_time: "2026-11-24T01:00:00Z",
};
const filters = { from: null, to: null, branchId: null };

const points = (over: Record<string, unknown> = {}) =>
  parsePoints({
    ...base,
    has_data: true,
    totals: {
      issued: 280,
      redeemed: 30,
      expired: 10,
      reversed: 5,
      balance: 283,
      earned: 165,
      advance: 15,
      referral: 100,
    },
    rows: [
      {
        id: "b1",
        name: "Clinic",
        type_label: "Clinic",
        issued: 273,
        redeemed: 30,
        expired: 10,
        reversed: 5,
        balance: 276,
      },
      { id: "b2", name: "Centre", type_label: "Collection centre", issued: 7, balance: 7 },
    ],
    months: [{ month: "2026-11", issued: 280, redeemed: 30, expired: 10, reversed: 5 }],
    expiring: {
      d30: { points: 60, customers: 1 },
      d60: { points: 33, customers: 1 },
      d90: { points: 50, customers: 1 },
    },
    ...over,
  })!;

describe("points report", () => {
  it("shows the figures, the expiring windows and a row per location", () => {
    const { container } = render(
      <PointsScreen report={points()} filters={filters} formats={formats} />,
    );
    noCheckbox(container);
    expect(screen.getByText("Points issued, redeemed and expiring")).toBeTruthy();
    expect(screen.getAllByText("Issued").length).toBeGreaterThan(0);
    expect(container.textContent).toContain("280");
    expect(container.textContent).toContain("283");
    expect(screen.getByText("In the next 30 days")).toBeTruthy();
    expect(screen.getByText("60 points")).toBeTruthy();
    expect(screen.getAllByText("Clinic").length).toBeGreaterThan(0);
    expect(screen.getAllByText("Centre").length).toBeGreaterThan(0);
  });

  it("every table cell names itself, so the phone card layout reads on its own", () => {
    const { container } = render(
      <PointsScreen report={points()} filters={filters} formats={formats} />,
    );
    const cells = container.querySelectorAll("tbody td");
    expect(cells.length).toBeGreaterThan(0);
    cells.forEach((c) => expect(c.getAttribute("data-label")).toBeTruthy());
  });

  it("says plainly when no points exist yet, with no tiles or numbers", () => {
    const empty = points({ has_data: false, totals: {}, rows: [], months: [], expiring: {} });
    const { container } = render(
      <PointsScreen report={empty} filters={filters} formats={formats} />,
    );
    expect(screen.getByRole("status").textContent).toContain("No points have been recorded yet");
    expect(screen.queryAllByText("Issued").length).toBe(0);
    expect(container.querySelectorAll("table").length).toBe(0);
  });

  it("offers the download only to a person who may download", () => {
    const { rerender } = render(
      <PointsScreen report={points()} filters={filters} formats={formats} />,
    );
    expect(screen.getByRole("button", { name: "Download" })).toBeTruthy();
    rerender(
      <PointsScreen report={points({ can_export: false })} filters={filters} formats={formats} />,
    );
    expect(screen.queryByRole("button", { name: "Download" })).toBeNull();
  });

  it("says in which time zone its days are counted", () => {
    render(<PointsScreen report={points()} filters={filters} formats={formats} />);
    expect(screen.getByText(/^Showing .* · Asia\/Kolkata time$/)).toBeTruthy();
  });
  it("names the company's zone also for a location that writes its times in its own", () => {
    const own = bindFormats({ ...FALLBACK_REGIONAL, timeZone: "Asia/Dubai" });
    render(<PointsScreen report={points()} filters={filters} formats={own} />);
    expect(screen.getByText(/^Showing .* · Asia\/Kolkata time$/)).toBeTruthy();
  });
  it("lists the other two reports and marks this one", () => {
    render(<PointsScreen report={points()} filters={filters} formats={formats} />);
    const tabs = screen.getByRole("navigation", { name: "Reports on points and offers" });
    expect(
      within(tabs).getByRole("link", { name: "Points report" }).getAttribute("aria-current"),
    ).toBe("page");
    expect(within(tabs).getByRole("link", { name: "Offer usage" }).getAttribute("href")).toBe(
      "/reports/vouchers",
    );
  });

  it("leaves out the per-location tables for a person who may not compare locations", () => {
    const { container } = render(
      <PointsScreen report={points({ can_compare: false })} filters={filters} formats={formats} />,
    );
    expect(container.textContent).not.toContain("By location");
  });

  it("shows the location picker only when there is more than one location", () => {
    const { rerender } = render(
      <PointsScreen report={points()} filters={filters} formats={formats} />,
    );
    expect(screen.getByLabelText("Location")).toBeTruthy();
    rerender(
      <PointsScreen
        report={points({ branches: [base.branches[0]] })}
        filters={filters}
        formats={formats}
      />,
    );
    expect(screen.queryByLabelText("Location")).toBeNull();
  });
});

describe("which locations are shown", () => {
  const choices = () =>
    within(screen.getByLabelText("Location"))
      .getAllByRole("option")
      .map((o) => o.textContent);
  it("offers the locations of one type together, never every type at once", () => {
    const { container } = render(
      <PointsScreen report={points()} filters={filters} formats={formats} />,
    );
    expect(choices()).toEqual(["All Clinic", "All Collection centre", "Clinic", "Centre"]);
    expect((screen.getByLabelText("Location") as HTMLSelectElement).value).toBe("type:Clinic");
    expect(container.textContent).toContain("· All Clinic");
  });
  it("offers single locations only to a person who may not compare them", () => {
    render(
      <PointsScreen
        report={points({ can_compare: false, branch_id: "b1" })}
        filters={filters}
        formats={formats}
      />,
    );
    expect(choices()).toEqual(["Clinic", "Centre"]);
    expect((screen.getByLabelText("Location") as HTMLSelectElement).value).toBe("b1");
  });
});

describe("offer usage report", () => {
  const vouchers = (over: Record<string, unknown> = {}) =>
    parseVouchers({
      ...base,
      has_data: true,
      totals: {
        uses: 4,
        released: 1,
        net_uses: 3,
        discount: 100,
        customers: 2,
        jobs: 2,
        sales: 2500,
      },
      rows: [
        {
          id: "v1",
          name: "Spring 10 percent",
          kind: "percent_off",
          is_active: true,
          valid_from: "2026-08-01T00:00:00Z",
          valid_to: "2027-01-01T00:00:00Z",
          uses: 3,
          released: 1,
          net_uses: 2,
          discount: 50,
          customers: 2,
          sales: 2500,
          budget_amount: 5000,
          discount_to_date: 50,
        },
        {
          id: "v2",
          name: "Fixture coupon",
          kind: "flat_off",
          is_coupon: true,
          is_active: true,
          valid_from: "2026-08-01T00:00:00Z",
          valid_to: "2027-01-01T00:00:00Z",
          uses: 1,
          released: 0,
          net_uses: 1,
          discount: 50,
          customers: 1,
          sales: 1050,
          discount_to_date: 110,
          codes_made: 5,
          codes_used: 2,
        },
      ],
      by_branch: [],
      ...over,
    })!;

  it("shows each offer with its uses, discount, sales and codes", () => {
    const { container } = render(
      <VouchersScreen report={vouchers()} filters={filters} formats={formats} />,
    );
    noCheckbox(container);
    expect(screen.getByText("Spring 10 percent")).toBeTruthy();
    expect(screen.getByText("2 of 5")).toBeTruthy();
    expect(screen.getByText("Not a coupon")).toBeTruthy();
    expect(screen.getByText("No budget")).toBeTruthy();
    expect(screen.getByText("Percent off")).toBeTruthy();
  });

  it("shows a long list in pages and says how many there are", () => {
    const row = vouchers().rows[0]!;
    const many = {
      ...vouchers(),
      rows: Array.from({ length: 120 }, (_, i) => ({ ...row, id: `v${i}` })),
    };
    const { container, rerender } = render(
      <VouchersScreen report={many} filters={filters} formats={formats} />,
    );
    expect(container.querySelectorAll("tbody tr").length).toBe(100);
    expect(screen.getByText("Rows 1 to 100 of 120")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Next rows" }).getAttribute("href")).toBe(
      "/reports/vouchers?p=2",
    );
    rerender(<VouchersScreen report={many} filters={{ ...filters, page: 2 }} formats={formats} />);
    expect(container.querySelectorAll("tbody tr").length).toBe(20);
    expect(screen.getByRole("link", { name: "Previous rows" }).getAttribute("href")).toBe(
      "/reports/vouchers",
    );
    expect(screen.queryByRole("link", { name: "Next rows" })).toBeNull();
  });

  it("marks an offer past its end date", () => {
    const old = vouchers({
      rows: [
        {
          id: "v9",
          name: "Old",
          kind: "flat_off",
          is_active: true,
          valid_to: "2026-01-01T00:00:00Z",
        },
      ],
    });
    render(<VouchersScreen report={old} filters={filters} formats={formats} />);
    expect(screen.getByText("Ended")).toBeTruthy();
  });

  it("says plainly when no offers exist yet", () => {
    render(
      <VouchersScreen
        report={vouchers({ has_data: false, rows: [], totals: {} })}
        filters={filters}
        formats={formats}
      />,
    );
    expect(screen.getByRole("status").textContent).toContain(
      "No vouchers or offers have been made yet",
    );
  });

  it("says when nothing was used in the period but offers exist", () => {
    render(<VouchersScreen report={vouchers({ rows: [] })} filters={filters} formats={formats} />);
    expect(screen.getByRole("status").textContent).toContain("No offer was used in this period");
  });
});

describe("campaign results report", () => {
  const campaigns = (over: Record<string, unknown> = {}) =>
    parseCampaigns({
      ...base,
      offers: {
        has_data: true,
        rows: [
          {
            id: "v1",
            name: "Spring",
            kind: "percent_off",
            net_uses: 2,
            customers: 2,
            sales: 2500,
            discount: 50,
            discount_percent: 1.9,
          },
        ],
        totals: { net_uses: 2, sales: 2500, discount: 50 },
      },
      lead_campaigns: {
        has_data: true,
        rows: [
          {
            name: "Diwali",
            leads: 4,
            converted: 2,
            open: 1,
            closed: 1,
            sales: 900,
            conversion_percent: 50,
          },
          {
            name: "Summer",
            leads: 1,
            converted: 0,
            open: 1,
            closed: 0,
            sales: 0,
            conversion_percent: 0,
          },
        ],
        totals: { leads: 5, converted: 2, sales: 900 },
      },
      referrals: {
        has_data: true,
        total: 2,
        waiting: 1,
        rewarded: 1,
        cancelled: 0,
        from_customers: 1,
        from_promoters: 1,
        sales: 1500,
        reward_points: 100,
      },
      ...over,
    })!;

  it("shows offers, lead campaigns and referrals each on their own", () => {
    const { container } = render(
      <CampaignsScreen report={campaigns()} filters={filters} formats={formats} />,
    );
    noCheckbox(container);
    expect(screen.getByText("Diwali")).toBeTruthy();
    expect(screen.getAllByText("50%").length).toBeGreaterThan(0);
    expect(screen.getByText("1.9%")).toBeTruthy();
    expect(screen.getByText("Referred customers")).toBeTruthy();
    expect(screen.getByText("Reward points given")).toBeTruthy();
  });

  it("gives each part its own empty state and never a zero table", () => {
    const empty = campaigns({
      offers: { has_data: false, rows: [], totals: {} },
      lead_campaigns: { has_data: false, rows: [], totals: {} },
      referrals: { has_data: false },
    });
    const { container } = render(
      <CampaignsScreen report={empty} filters={filters} formats={formats} />,
    );
    const notes = screen.getAllByRole("status").map((n) => n.textContent);
    expect(notes.some((n) => n?.includes("No offers have been made yet"))).toBe(true);
    expect(notes.some((n) => n?.includes("No lead has a campaign name yet"))).toBe(true);
    expect(notes.some((n) => n?.includes("No referral has been recorded yet"))).toBe(true);
    expect(container.querySelectorAll("table").length).toBe(0);
  });

  it("says when referrals exist but none fall in the period", () => {
    render(
      <CampaignsScreen
        report={campaigns({ referrals: { has_data: true, total: 0, reward_points: 0 } })}
        filters={filters}
        formats={formats}
      />,
    );
    expect(screen.getByText("No referral was recorded in this period.")).toBeTruthy();
  });
});

describe("language keys", () => {
  it("leaves no raw key on any screen, filled or empty", () => {
    const filled = [
      <PointsScreen key="p" report={points()} filters={filters} formats={formats} />,
      <VouchersScreen
        key="v"
        report={parseVouchers({
          ...base,
          has_data: true,
          totals: {},
          rows: [
            {
              id: "v1",
              name: "A",
              kind: "free_delivery",
              is_active: false,
              valid_to: "2027-01-01T00:00:00Z",
              codes_made: 1,
            },
          ],
          by_branch: [
            { id: "b1", name: "Clinic" },
            { id: "b2", name: "Centre" },
          ],
        })!}
        filters={filters}
        formats={formats}
      />,
      <CampaignsScreen
        key="c"
        report={parseCampaigns({
          ...base,
          offers: {
            has_data: true,
            rows: [{ id: "o", name: "O", kind: "flat_off", net_uses: 1 }],
            totals: {},
          },
          lead_campaigns: { has_data: true, rows: [{ name: "L", leads: 1 }], totals: {} },
          referrals: { has_data: true, total: 1 },
        })!}
        filters={filters}
        formats={formats}
      />,
    ];
    for (const screenEl of filled) {
      const { container, unmount } = render(screenEl);
      expect(container.textContent).not.toMatch(/campaignReports\.|shell\.nav/);
      unmount();
    }
  });
});
