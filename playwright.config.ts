import { defineConfig } from "@playwright/test";

// CI installs Chromium with `npx playwright install chromium`. Locally you can point
// PLAYWRIGHT_CHROMIUM_EXECUTABLE at an installed Chromium.
//
// The browser gates sign in for real: they need a local Supabase with the migrations, both seed
// files and `node scripts/provision-accounts.mjs --test-users`, and these environment values:
// NEXT_PUBLIC_SUPABASE_URL, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY, SUPABASE_SERVICE_ROLE_KEY,
// TEST_USER_PASSWORD, EMAIL_PROVIDER=test-outbox, HOMEDESK_TEST_OUTBOX_DIR and DATABASE_URL.
const executablePath = process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE;
const port = Number(process.env.PORT ?? 3100);

export default defineConfig({
  testDir: "tests",
  fullyParallel: true,
  retries: 0,
  reporter: [["list"]],
  use: {
    baseURL: `http://localhost:${port}`,
    launchOptions: executablePath ? { executablePath, args: ["--no-sandbox"] } : {},
    trace: "off",
  },
  projects: [
    { name: "sign-in", testMatch: /e2e\/auth\.setup\.ts/ },
    { name: "gates", testMatch: /(e2e|widths)\/.*\.spec\.ts/, dependencies: ["sign-in"] },
  ],
  webServer: {
    command: `npx next start -p ${port}`,
    url: `http://localhost:${port}/api/version`,
    reuseExistingServer: !process.env.CI,
    timeout: 60_000,
  },
});
