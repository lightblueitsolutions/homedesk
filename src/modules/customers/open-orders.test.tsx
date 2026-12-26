import { render, screen, waitFor } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { CustomersProvider } from "./components/CustomersProvider";
import { OpenOrders } from "./components/OpenOrders";
import type { CustomersRepository } from "./data/repository";
import type { CustomerHistory, Viewer } from "./types";

const viewer = {
  staffId: "s",
  isOwner: false,
  permissions: {
    view: true,
    edit: true,
    removeFlag: false,
    changeMobile: false,
    merge: false,
    anonymise: false,
    import: false,
    manageSettings: false,
  },
  label: { singular: "Customer", plural: "Customers" },
  countryCode: "+91",
} satisfies Viewer;
const row = (n: number, over = {}) => ({
  id: `d${n}`,
  job_number: `PD-00000${n}`,
  workspace_name: "Parcels",
  branch_name: "Main",
  stage_name: "Packed",
  stage_tag: null,
  is_open: true,
  is_pending_lead: false,
  is_deferred: false,
  is_cancelled: false,
  is_completed: false,
  needs_text: "Two boxes",
  requested_on: "2026-12-26",
  created_at: "2026-12-26T05:00:00Z",
  ...over,
});
const show = (history: () => Promise<CustomerHistory | null>) => {
  const repo = { history: vi.fn(history) } as unknown as CustomersRepository;
  return render(
    <CustomersProvider viewer={viewer} repository={repo}>
      <OpenOrders customerId="c1" />
    </CustomersProvider>,
  );
};
const answer = (open: number, rows: ReturnType<typeof row>[]) =>
  ({ orders: { open, total: rows.length, rows } }) as unknown as CustomerHistory;

describe("open orders of a known mobile (DL-5918)", () => {
  it("lists the open orders with a link each, and leaves the finished ones out", async () => {
    show(async () => answer(2, [row(1), row(2), row(3, { is_open: false })]));
    const link = await screen.findByRole("link", { name: "PD-000001" });
    expect(link.getAttribute("href")).toBe("/jobs/d1");
    // The entry is half filled: the order opens beside it, never over it.
    expect(link.getAttribute("target")).toBe("_blank");
    expect(screen.getByText("2 open jobs")).toBeTruthy();
    expect(screen.getAllByText(/Parcels · Packed/)).toHaveLength(2);
    expect(screen.queryByText("PD-000003")).toBeNull();
  });

  it("says when more are open than fit", async () => {
    show(async () =>
      answer(
        7,
        [1, 2, 3, 4, 5].map((n) => row(n)),
      ),
    );
    expect(await screen.findByText("7 open jobs")).toBeTruthy();
    expect(screen.getByText("and 2 more")).toBeTruthy();
  });

  it("shows nothing when none is open, when nothing may be seen, and when the read fails", async () => {
    for (const h of [
      async () => answer(0, [row(3, { is_open: false })]),
      async () => null,
      async () => {
        throw new Error("x");
      },
    ]) {
      const { container, unmount } = show(h);
      await waitFor(() => expect(container.textContent).toBe(""));
      unmount();
    }
  });
});
