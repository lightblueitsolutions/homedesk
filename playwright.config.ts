import { defineConfig } from "@playwright/test";

// CI installs Chromium with `npx playwright install chromium`. Locally you can point
// PLAYWRIGHT_CHROMIUM_EXECUTABLE at an installed Chromium.
const executablePath = process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE;
const port = Number(process.env.PORT ?? 3100);

export default defineConfig({
  testDir: "tests",
  testMatch: /(e2e|widths)\/.*\.spec\.ts/,
  fullyParallel: true,
  retries: 0,
  reporter: [["list"]],
  use: {
    baseURL: `http://localhost:${port}`,
    launchOptions: executablePath ? { executablePath, args: ["--no-sandbox"] } : {},
    trace: "off",
  },
  webServer: {
    command: `npx next start -p ${port}`,
    url: `http://localhost:${port}`,
    reuseExistingServer: !process.env.CI,
    timeout: 60_000,
  },
});
