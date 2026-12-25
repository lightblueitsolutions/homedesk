import { expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import { FieldHome } from "./components/FieldHome";
import type { FieldHomeData } from "./model";

// A job card's name holds the words on it, so a person who speaks to the phone or listens to it
// gets the same card (accessibility check "label in name").
it("names each job card with the words people see on it", () => {
  const data = {
    server_time: "2026-11-23T10:00:00Z",
    upcoming: [
      {
        id: "j1",
        job_number: "PD-000007",
        workspace: "Delivery",
        stage_tag: "dispatched",
        stage_name: "Sent out",
        requested_on: "2026-11-23",
        requested_window: null,
        customer_name: "Asha",
        address_text: "12 Lake Road",
        landmark: null,
        latitude: null,
        longitude: null,
        is_dispatched: true,
        entered_at: "2026-11-23T09:00:00Z",
        stage_changed_at: "2026-11-23T09:30:00Z",
      },
    ],
    completed_today: [],
  } as unknown as FieldHomeData;
  render(<FieldHome data={data} timeZone="Asia/Kolkata" />);
  const card = screen.getByRole("link", { name: /^Open job PD-000007/ });
  expect(card.getAttribute("href")).toBe("/field/jobs/j1");
  expect(screen.getByRole("link", { name: /PD-000007.*Asha.*12 Lake Road/ })).toBe(card);
});
