import { defineConfig } from "@playwright/test";

// @ts-expect-error plain JS helper shared with the CI gates
import { browserPlan } from "./scripts/test-parts.mjs";

// CI installs Chromium with `npx playwright install chromium`. Locally you can point
// PLAYWRIGHT_CHROMIUM_EXECUTABLE at an installed Chromium.
//
// The browser gates sign in for real: they need a local Supabase with the migrations, both seed
// files and `node scripts/provision-accounts.mjs --test-users`, and these environment values:
// NEXT_PUBLIC_SUPABASE_URL, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY, SUPABASE_SERVICE_ROLE_KEY,
// TEST_USER_PASSWORD, EMAIL_PROVIDER=test-outbox, HOMEDESK_TEST_OUTBOX_DIR and DATABASE_URL.
const executablePath = process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE;
// CI runs the browser tests in two parts side by side, BROWSER_PART=1/2 and 2/2 (DL-5263). Without it: all.
const plan = browserPlan();
const resultFile = process.env.BROWSER_RESULT;
const port = Number(process.env.PORT ?? 3100);

export default defineConfig({
  testDir: "tests",
  fullyParallel: true,
  retries: 0,
  reporter: resultFile ? [["list"], ["json", { outputFile: resultFile }]] : [["list"]],
  use: {
    baseURL: `http://localhost:${port}`,
    launchOptions: executablePath ? { executablePath, args: ["--no-sandbox"] } : {},
    trace: "off",
  },
  projects: [
    { name: "sign-in", testMatch: /e2e\/auth\.setup\.ts/ },
    { name: "gates", testMatch: plan.gates, dependencies: ["sign-in"] },
    // Phase 1 acceptance run (T12): walks Ibrahim's flow end to end and changes data (including
    // the separation tenant's settings), so it starts only after every gate has finished.
    ...(plan.acceptance
      ? [
          {
            name: "acceptance",
            testMatch: plan.acceptance,
            dependencies: ["gates"],
            fullyParallel: false,
          },
        ]
      : []),
  ],
  webServer: {
    command: `npx next start -p ${port}`,
    url: `http://localhost:${port}/api/version`,
    reuseExistingServer: !process.env.CI,
    timeout: 60_000,
  },
});
