import { randomUUID } from "node:crypto";
import { expect, test } from "@playwright/test";
import { storageStateFor } from "./people";

// Customer location by link (DL-1200 to DL-1214), signed in for real on local Supabase. Staff make a
// one-time link from the job sheet; the customer opens it on a phone with no sign-in, the browser
// gives the location, and the point appears on the order. Every rule (guessing, replay, expiry,
// uses, switch, separation, permissions, history) is tested in full in the database
// (99_locate_links); here the real screens and routes do it end to end.

// The seeded confirmed order (PD-900002). Not the seeded Pending lead (PD-900001): the daily
// auto-cancel (DL-011, 3:00 AM company time = 21:30 UTC for Demo Healthcare) cancels a pending lead
// that was seeded before it, and a cancelled order rightly refuses new links and pins (DL-2100).
const JOB = "d1e00000-0000-4000-8000-000000000002";

test.describe("location by link", () => {
  // One after the other: both tests work on the same order, and placing a pin ends that order's open
  // links (review S1), so a pin placed in parallel could end the link the first test just made.
  test.describe.configure({ mode: "serial" });

  test("staff send a link, the customer shares from a phone, the order shows the point", async ({
    browser,
  }) => {
    const desk = await browser.newContext({ storageState: storageStateFor("staff") });
    const page = await desk.newPage();
    await page.goto(`/jobs/${JOB}`);
    const panel = page.locator(".locate-panel");
    await expect(panel.getByRole("heading", { name: "Customer location" })).toBeVisible();
    // Make a link the way the Copy button does, through the real staff route.
    const made = await page.request.post("/api/locate/new_link", {
      data: { jobId: JOB, channel: "copy", requestKey: randomUUID() },
      headers: { Origin: new URL(page.url()).origin },
    });
    expect(made.status()).toBe(200);
    const { link } = (await made.json()) as { link: { url: string } };
    expect(link.url).toMatch(/\/l\/[A-Za-z0-9_-]{43}$/);

    // The customer: a phone, nobody signed in, location allowed in the browser.
    const phone = await browser.newContext({
      storageState: storageStateFor("nobody"),
      viewport: { width: 360, height: 740 },
      geolocation: { latitude: 9.9771, longitude: 76.2899 },
      permissions: ["geolocation"],
    });
    const customer = await phone.newPage();
    await customer.goto(new URL(link.url).pathname);
    await expect(customer.getByText("Thank you. Your location is saved.")).toBeVisible();
    await expect(customer.getByText("Powered by HomeDesk")).toBeVisible();
    const width = await customer.evaluate(() => document.documentElement.scrollWidth);
    expect(width).toBeLessThanOrEqual(360);

    // The same link cannot be used again.
    const again = await phone.newPage();
    await again.goto(new URL(link.url).pathname);
    await expect(again.getByText("This link has already been used. Thank you.")).toBeVisible();

    // The order now shows the customer's point.
    await page.reload();
    await expect(panel.getByText("9.977100, 76.289900").first()).toBeVisible();
    await expect(panel.getByRole("link", { name: "Open in Maps" })).toHaveAttribute(
      "href",
      /query=9\.977100,76\.289900/,
    );
    await phone.close();
    await desk.close();
  });

  test("a staff member can move the pin; another company's order is not found", async ({
    browser,
  }) => {
    const desk = await browser.newContext({ storageState: storageStateFor("staff") });
    const page = await desk.newPage();
    await page.goto(`/jobs/${JOB}`);
    const origin = new URL(page.url()).origin;
    const moved = await page.request.post("/api/locate/set_point", {
      data: {
        jobId: JOB,
        source: "pin",
        latitude: 9.9812,
        longitude: 76.2833,
        requestKey: randomUUID(),
      },
      headers: { Origin: origin },
    });
    expect(moved.status()).toBe(200);
    await page.reload();
    await expect(
      page.locator(".locate-panel").getByText("Pin placed by staff").first(),
    ).toBeVisible();
    const other = await page.request.post("/api/locate/set_point", {
      data: {
        jobId: "e2e00000-0000-4000-8000-0000000000ff",
        source: "pin",
        latitude: 9.9,
        longitude: 76.2,
        requestKey: randomUUID(),
      },
      headers: { Origin: origin },
    });
    expect(other.status()).toBe(404);
    await desk.close();
  });

  test("a guessed link shows nothing about any order", async ({ page }) => {
    await page.goto(`/l/${"x".repeat(43)}`);
    await expect(page.getByText("This link does not work.")).toBeVisible();
    const res = await page.request.post(`/api/l/${"x".repeat(43)}`, {
      data: { latitude: 9.9, longitude: 76.2 },
      headers: { Origin: new URL(page.url()).origin },
    });
    expect(res.status()).toBe(404);
  });
});
