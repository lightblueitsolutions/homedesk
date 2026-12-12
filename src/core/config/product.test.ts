import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { t } from "@/core/i18n";
import { PRODUCT_NAME } from "./product";

describe("product name from one setting (§16)", () => {
  it("t() fills {Product} by itself, with or without other values", () => {
    expect(t("shell.product.name")).toBe(PRODUCT_NAME);
    expect(t("access.email.codeBody", { code: "123456" })).toContain(
      `Your ${PRODUCT_NAME} sign-in`,
    );
  });

  it("no language text writes the product name literally", () => {
    const dir = join(__dirname, "../../locales/en");
    const literal = readdirSync(dir)
      .filter((f) => f.endsWith(".json"))
      .filter((f) => readFileSync(join(dir, f), "utf8").includes(PRODUCT_NAME));
    expect(literal).toEqual([]);
  });
});
