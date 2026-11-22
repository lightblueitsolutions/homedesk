import { describe, expect, it } from "vitest";
// @ts-expect-error plain JS helper shared with the build gate
import { scanText } from "../../scripts/checkbox-scan.mjs";

const word = ["check", "box"].join("");
const Word = "Check" + "box";

describe("tick-box ban scanner", () => {
  it("catches the banned forms", () => {
    expect(scanText(`<input type="${word}" />`).length).toBe(1);
    expect(scanText(`<div role='${word}'>`).length).toBe(1);
    expect(scanText(`import { ${Word} } from "x";`).length).toBe(1);
    expect(scanText(`<${Word} checked />`).length).toBeGreaterThan(0);
    expect(scanText(`document.querySelector("input[type=${word}]")`).length).toBe(1);
  });
  it("lets switches and ordinary code through", () => {
    expect(scanText(`<button role="switch" aria-checked="true" />`)).toEqual([]);
    expect(scanText(`const checked = true; // a tick icon is fine`)).toEqual([]);
  });
});
