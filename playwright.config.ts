import { defineConfig } from "@playwright/test";

// @ts-expect-error plain JS helper shared with the CI gates
import { BROWSER_STEPS, browserPlan } from "./scripts/test-parts.mjs";

// CI installs Chromium with `npx playwright install chromium`. Locally you can point
// PLAYWRIGHT_CHROMIUM_EXECUTABLE at an installed Chromium.
//
// The browser gates sign in for real: they need a local Supabase with the migrations, both seed
// files and `node scripts/provision-accounts.mjs --test-users`, and these environment values:
// NEXT_PUBLIC_SUPABASE_URL, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY, SUPABASE_SERVICE_ROLE_KEY,
// TEST_USER_PASSWORD, EMAIL_PROVIDER=test-outbox, HOMEDESK_TEST_OUTBOX_DIR and DATABASE_URL.
const executablePath = process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE;
// CI runs the browser tests in parts side by side, BROWSER_PART=1/3 to 3/3 (DL-5263). Without it: all.
const plan = browserPlan();
const steps: string[] = BROWSER_STEPS.filter((name: string) => plan[name]);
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
    // One step after the other: "acceptance" and "final" change data (including the separation tenant's
    // settings), so they start only after every gate has finished.
    ...steps.map((name, i) => ({
      name,
      testMatch: plan[name],
      dependencies: [steps[i - 1] ?? "sign-in"],
      fullyParallel: name === "gates",
      ...(name === "final" ? { workers: 1 } : {}),
    })),
  ],
  webServer: {
    command: `npx next start -p ${port}`,
    url: `http://localhost:${port}/api/version`,
    reuseExistingServer: !process.env.CI,
    timeout: 60_000,
  },
});
