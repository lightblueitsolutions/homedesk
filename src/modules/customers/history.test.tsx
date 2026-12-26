import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { CustomersProvider } from "./components/CustomersProvider";
import { HistoryTab } from "./components/HistoryTab";
import { createMemoryCustomersRepository, sampleCustomersStore } from "./data/memory";
import { changedFields, paymentKind } from "./lib/history";
import { handleCustomers } from "./server/handler";
import type { CustomerHistory, Viewer } from "./types";

const C1 = "c0000000-0000-4000-8000-000000000001";
const viewer: Viewer = {
  staffId: "s",
  isOwner: true,
  permissions: {
    view: true,
    edit: true,
    removeFlag: true,
    changeMobile: true,
    merge: true,
    anonymise: true,
    import: true,
    manageSettings: true,
  },
  label: { singular: "Customer", plural: "Customers" },
  countryCode: "+91",
};
const order = (n: number, over = {}) => ({
  id: `d0000000-0000-4000-8000-00000000000${n}`,
  job_number: `PD-00000${n}`,
  workspace_name: "Parcels",
  branch_name: "Main",
  stage_name: "New",
  stage_tag: "new",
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
const full: CustomerHistory = {
  created_at: "2026-12-01T05:00:00Z",
  created_by: "Desk Person",
  orders: {
    open: 1,
    total: 2,
    rows: [order(1), order(2, { is_open: false, is_completed: true, stage_name: "Completed" })],
  },
  payments: {
    count: 2,
    total: 290,
    rows: [
      {
        id: "p1",
        at: "2026-12-26T06:00:00Z",
        kind: "final",
        mode: "UPI",
        amount: 290,
        is_pay_later: false,
        job_id: order(1).id,
        job_number: "PD-000001",
        by: "Desk Person",
      },
      {
        id: "p2",
        at: "2026-12-26T06:00:00Z",
        kind: "final",
        mode: "Pay Later",
        amount: 100,
        is_pay_later: true,
        job_id: null,
        job_number: null,
        by: null,
      },
    ],
  },
  ratings: {
    count: 1,
    rows: [
      {
        id: "r1",
        at: "2026-12-26T07:00:00Z",
        job_id: order(1).id,
        job_number: "PD-000001",
        product_stars: 2,
        driver_stars: 5,
        service_stars: null,
        lowest_stars: 2,
        comment: "Box was open",
      },
    ],
  },
  changes: {
    count: 2,
    rows: [
      {
        id: "a1",
        at: "2026-12-26T07:00:00Z",
        part: "address",
        what: "changed",
        fields: ["address_line1", "city", "landmark"],
        name: null,
        by: "Desk Person",
        is_system: false,
      },
      {
        id: "a2",
        at: "2026-12-26T07:00:00Z",
        part: "flag",
        what: "added",
        fields: null,
        name: "Gate locked",
        by: null,
        is_system: true,
      },
    ],
  },
};

afterEach(cleanup);

function show(history: CustomerHistory | undefined) {
  const store = sampleCustomersStore();
  if (history) store.history[C1] = history;
  const repo = createMemoryCustomersRepository(store);
  const spy = vi.spyOn(repo, "history");
  render(
    <CustomersProvider repository={repo} viewer={viewer}>
      <HistoryTab customerId={C1} />
    </CustomersProvider>,
  );
  return { spy, repo };
}

describe("customer page: jobs and history (DL-5913)", () => {
  it("lists open and past orders, payments, ratings and changes with who did them", async () => {
    show(full);
    const orders = await screen.findByTestId("customer-orders");
    expect(within(orders).getByRole("link", { name: "PD-000001" }).getAttribute("href")).toBe(
      `/jobs/${order(1).id}`,
    );
    expect(within(orders).getByText("Completed")).toBeTruthy();
    expect(screen.getByText("1 open job, 2 in all")).toBeTruthy();
    const payments = screen.getByTestId("customer-payments");
    expect(within(payments).getByText("Put on Pay Later")).toBeTruthy();
    expect(within(payments).getByText(/UPI · Taken by Desk Person/)).toBeTruthy();
    expect(within(screen.getByTestId("customer-ratings")).getByText("Box was open")).toBeTruthy();
    const changes = screen.getByTestId("customer-changes");
    expect(within(changes).getByText("Address changed: address, landmark")).toBeTruthy();
    expect(within(changes).getByText("Flag added: Gate locked")).toBeTruthy();
    expect(within(changes).getByText(/HomeDesk$/)).toBeTruthy();
  });

  it("leaves the ratings out for a person who may not read them", async () => {
    show({ ...full, ratings: null });
    await screen.findByTestId("customer-orders");
    expect(screen.queryByText("Ratings")).toBeNull();
  });

  it("asks for a longer list only when there is more", async () => {
    const { spy } = show({ ...full, orders: { ...full.orders, total: 60 } });
    fireEvent.click(await screen.findByRole("button", { name: "Show more" }));
    await waitFor(() => expect(spy).toHaveBeenLastCalledWith(C1, 100));
  });

  it("stops asking at the most the database gives, and says so", async () => {
    const { spy } = show({ ...full, orders: { ...full.orders, total: 900 } });
    for (const n of [100, 400, 500]) {
      fireEvent.click(await screen.findByRole("button", { name: "Show more" }));
      await waitFor(() => expect(spy).toHaveBeenLastCalledWith(C1, n));
    }
    expect(await screen.findByText("The newest 2 of 900 are shown.")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Show more" })).toBeNull();
  });

  it("says so when it cannot be read, and tries again", async () => {
    const { repo } = show(undefined);
    expect((await screen.findByRole("alert")).textContent).toBe("The history could not be loaded.");
    vi.mocked(repo.history).mockResolvedValue(full);
    fireEvent.click(screen.getByRole("button", { name: "Try again" }));
    expect(await screen.findByTestId("customer-orders")).toBeTruthy();
  });

  it("names an address once, and Pay Later as a promise", () => {
    expect(changedFields({ fields: ["address_text", "city", "label", "label_text"] })).toEqual([
      "address",
      "label",
    ]);
    expect(paymentKind({ kind: "final", is_pay_later: true })).toBe("pay_later");
    expect(paymentKind({ kind: "refund", is_pay_later: true })).toBe("refund");
  });

  it("the server refuses a person without the right, and a silly length", async () => {
    const repo = { history: vi.fn(async () => full) } as never;
    const who = (view: boolean) =>
      ({ isOwner: false, permissions: view ? { "customers.view": "full" } : {} }) as never;
    const ask = (view: boolean, limit: unknown) =>
      handleCustomers(who(view), repo, { op: "history", id: C1, limit });
    expect((await ask(false, 25)).status).toBe(403);
    expect((await ask(true, 0)).status).toBe(400);
    expect((await ask(true, 501)).status).toBe(400);
    expect((await ask(true, 25)).status).toBe(200);
  });
});
