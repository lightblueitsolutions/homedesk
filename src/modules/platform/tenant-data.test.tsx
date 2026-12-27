import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { loadTenantData } from "./server/data";
import { TenantDataCard } from "./ui/TenantSections";

vi.mock("server-only", () => ({}));

// Ibrahim, 25 Dec 2026: HomeDesk's own people see nothing of a company's users, customers or orders.
describe("a company's page for HomeDesk's own people", () => {
  it("reads the locations and never a customer or an order", async () => {
    const asked: string[] = [];
    const db = {
      from: (table: string) => {
        asked.push(table);
        const q = {
          select: () => q,
          eq: () => q,
          order: async () => ({
            data: [{ id: "b1", name: "Main", trade_name: "Demo Lab", is_active: true }],
          }),
        };
        return q;
      },
    };
    const data = await loadTenantData(db as never, "t1");
    expect(asked).toEqual(["branches"]);
    expect(data).toEqual({
      branches: [{ id: "b1", name: "Main", tradeName: "Demo Lab", isActive: true }],
    });
  });

  it("shows the locations only", () => {
    render(
      <TenantDataCard
        data={{ branches: [{ id: "b1", name: "Main", tradeName: "Demo Lab", isActive: true }] }}
      />,
    );
    expect(screen.getByText("Demo Lab")).toBeTruthy();
    expect(screen.queryByText(/Customers|jobs/i)).toBeNull();
  });
});
