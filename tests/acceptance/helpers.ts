import { spawnSync } from "node:child_process";
import { expect, type Browser, type BrowserContext, type Page } from "@playwright/test";
import { signIn } from "../e2e/people";

// Shared helpers for the Phase 1 acceptance run (T12). These tests change data, so they run in
// their own Playwright project after every gate has finished (playwright.config.ts).

export const W = {
  pharmacy: "d1a00000-0000-4000-8000-000000000001",
  lab: "d1a00000-0000-4000-8000-000000000002",
  septDeliveries: "e2a00000-0000-4000-8000-000000000001",
} as const;

export const SEPT_TENANT_ID = "e2000000-0000-4000-8000-000000000000";

/** Runs one SQL statement on the local test database and returns the text result. */
export function sql(query: string): string {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set (see playwright.config.ts).");
  const r = spawnSync("psql", [url, "-X", "-q", "-t", "-A", "-v", "ON_ERROR_STOP=1", "-c", query], {
    encoding: "utf8",
  });
  if (r.status !== 0) throw new Error(`psql failed: ${r.stderr}`);
  return r.stdout.trim();
}

/** A browser window signed in for real as one seeded person. */
export async function contextAs(
  browser: Browser,
  baseURL: string,
  username: string,
  options: Parameters<Browser["newContext"]>[0] = {},
): Promise<BrowserContext> {
  const jar = await signIn(baseURL, username);
  const storageState = await jar.storageState();
  await jar.dispose();
  return browser.newContext({ baseURL, storageState, ...options });
}

/** A phone: 390 by 844, touch, location allowed and set near the demo addresses. */
export const phone = {
  viewport: { width: 390, height: 844 },
  hasTouch: true,
  isMobile: true,
  permissions: ["geolocation"],
  geolocation: { latitude: 9.97, longitude: 76.25 },
};

/** A mobile number nobody else in the seed or another run uses. */
export function freshMobile(): string {
  return `9${String(Date.now()).slice(-6)}${Math.floor(100 + Math.random() * 900)}`;
}

/**
 * Fills the shared address form (standard 12.5) with a Kochi address: line 1, city, the state when
 * the company has none set, and the PIN code.
 */
export async function fillAddress(page: Page, line1: string): Promise<void> {
  await page.getByRole("textbox", { name: "Address line 1" }).fill(line1);
  await page.getByRole("textbox", { name: "City" }).fill("Kochi");
  const state = page.getByRole("combobox", { name: "State / region" });
  if ((await state.inputValue()) === "") await state.selectOption({ label: "Kerala" });
  await page.getByRole("textbox", { name: "PIN code" }).fill("682001");
}

/** Fills the one-screen first entry (workspace, customer, address, how the location came, need) and saves it. */
export async function firstEntry(
  page: Page,
  workspaceId: string,
  input: { mobile: string; name: string; needs: string },
): Promise<{ id: string; ms: number }> {
  await page.goto(`/jobs/new?w=${workspaceId}`);
  await page.waitForLoadState("networkidle");
  const started = Date.now();
  await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(input.mobile);
  await page.getByRole("textbox", { name: "Name", exact: true }).fill(input.name);
  await fillAddress(page, "12 Acceptance Street");
  // How the location came (DL-321): asked for deliveries and home visits only.
  const typed = page.getByRole("button", { name: "Typed address only" });
  if (await typed.isVisible()) await typed.click();
  await page.getByRole("textbox", { name: "What is needed" }).fill(input.needs);
  await page.getByRole("button", { name: "Save entry" }).click();
  await page.waitForURL(/\/jobs\/[0-9a-f-]{36}/);
  const ms = Date.now() - started;
  // The address changes a moment before the entry page is gone, and both show the workspace's own details.
  await expect(page.getByRole("button", { name: "Save entry" })).toHaveCount(0);
  const id = /\/jobs\/([0-9a-f-]{36})/.exec(page.url())![1]!;
  return { id, ms };
}

/** Seconds shown by a live timer ("1m 05s", "2h 03m", "7s"). */
export function timerSeconds(text: string | null): number {
  const t = text ?? "";
  const h = Number(/(\d+)h/.exec(t)?.[1] ?? 0);
  const m = Number(/(\d+)m/.exec(t)?.[1] ?? 0);
  const s = Number(/(\d+)s/.exec(t)?.[1] ?? 0);
  return h * 3600 + m * 60 + s;
}

/** The page never scrolls sideways at this width. */
export async function expectNoSidewaysScroll(page: Page, width: number, label: string) {
  await page.setViewportSize({ width, height: 900 });
  await page.waitForTimeout(80);
  const r = await page.evaluate(() => ({
    scroll: document.documentElement.scrollWidth,
    client: document.documentElement.clientWidth,
  }));
  expect(r.scroll, `${label} scrolls sideways at ${width}px`).toBeLessThanOrEqual(r.client);
}
