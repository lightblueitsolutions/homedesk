import { defineConfig } from "vitest/config";
import { fileURLToPath } from "node:url";

// Tests that run app code against a real, throwaway database (CI "Database gates"). They change its
// data, so tests/database-app/guard.ts lets them run only against this computer.
export default defineConfig({
  resolve: {
    alias: {
      "@": fileURLToPath(new URL("./src", import.meta.url)),
      "server-only": fileURLToPath(new URL("./tests/database-app/empty.ts", import.meta.url)),
    },
  },
  test: {
    passWithNoTests: false,
    environment: "node",
    include: ["tests/database-app/**/*.test.ts"],
    testTimeout: 120_000,
    hookTimeout: 120_000,
    fileParallelism: false,
  },
});
