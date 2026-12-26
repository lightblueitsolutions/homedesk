import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { describe, expect, it } from "vitest";
import { NOT_COUNTED_PATHS, SIGN_IN_PATHS } from "./sign-in-paths";

const app = join(process.cwd(), "src/app");
const posix = (p: string) => p.replaceAll("\\", "/");
const routes = readdirSync(join(app, "api"), { recursive: true, encoding: "utf8" })
  .map(posix)
  .filter((f) => f.endsWith("/route.ts"));
const pathOf = (route: string) => `/api/${posix(dirname(route))}`;

describe("the sign-in limit in the host's firewall (TC-P22M4-21)", () => {
  it("every route that signs in or checks a password or code is counted, or named as not counted", () => {
    const tried = routes
      .filter(
        (r) =>
          r.startsWith("auth/") ||
          readFileSync(join(app, "api", r), "utf8").includes("signInAttempt: true"),
      )
      .map(pathOf);
    const listed = [...SIGN_IN_PATHS, ...NOT_COUNTED_PATHS].filter((p) => p.startsWith("/api/"));
    expect(listed.sort()).toEqual(tried.sort());
  });

  it("every form of the console's sign-in is counted", () => {
    const source = readFileSync(
      join(process.cwd(), "src/modules/console/server/sign-in.ts"),
      "utf8",
    );
    const named = [...source.matchAll(/"(\/(?:sign-in|set-up)[a-z/-]*)"/g)].map((m) => m[1]!);
    // Pages that only show something, and the last step, which tries nothing.
    const shown = ["/set-up/used", "/set-up/finish", "/sign-in/ended"];
    const console = SIGN_IN_PATHS.filter((p) => !p.startsWith("/api/"));
    expect([...new Set(named)].filter((p) => !shown.includes(p)).sort()).toEqual(console.sort());
  });
});
