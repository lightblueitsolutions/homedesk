import { expect, type Locator } from "@playwright/test";

/** True once React has taken over the element (the page's code is running). */
export const isLive = (el: Locator) =>
  el.evaluate((node) => Object.keys(node).some((k) => k.startsWith("__reactFiber$")));

/**
 * Waits until a button works. The server's page shows its buttons a moment before the page's code
 * runs, and a press in that moment does nothing: a test that presses at once then waits for ever.
 */
export async function untilLive(el: Locator): Promise<void> {
  await expect.poll(() => isLive(el), { timeout: 15_000 }).toBe(true);
}
