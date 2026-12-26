import { readdirSync } from "node:fs";
import { dirname, join, relative, sep } from "node:path";
import { describe, expect, it } from "vitest";
import { NOT_COUNTED_PATHS, SIGN_IN_PATHS } from "./sign-in-paths";

const root = join(process.cwd(), "src/app");
const paths = readdirSync(join(root, "api/auth"), { recursive: true, encoding: "utf8" })
  .filter((f) => /(^|[\\/])route\.ts$/.test(f))
  .map(
    (f) =>
      "/" +
      relative(root, dirname(join(root, "api/auth", f)))
        .split(sep)
        .join("/"),
  )
  .sort();

describe("the sign-in limit in the host's firewall (TC-P22M4-21)", () => {
  it("every path under /api/auth/ is counted, or named as not counted", () => {
    expect([...SIGN_IN_PATHS, ...NOT_COUNTED_PATHS].sort()).toEqual(paths);
  });
});
