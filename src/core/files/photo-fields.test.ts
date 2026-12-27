import { readFileSync, readdirSync } from "node:fs";
import { expect, it } from "vitest";

// Files of rows, not photos.
const TABLES = [
  "CompanyHolidaysScreen.tsx",
  "ImportScreen.tsx",
  "LeadImportScreen.tsx",
  "MatchScreen.tsx",
  "PincodePanel.tsx",
];
// Hand the photo to savePhotoDetail or uploadForm, which make it smaller.
const HANDS_ON = ["CustomField.tsx", "SheetPanels.tsx"];
const MAKES_SMALLER = /\b(fitPhoto|shrinkPhoto|uploadForm|toBlob)[()]/;

it("every field that takes a photo makes a big one smaller before it is sent (DL-6230)", () => {
  const files = readdirSync("src", { recursive: true, encoding: "utf8" })
    .filter((f) => f.endsWith(".tsx") && !f.includes(".test."))
    .map((f) => ({ f, text: readFileSync(`src/${f}`, "utf8") }))
    .filter(({ text }) => text.includes('type="file"'));
  expect(files.length).toBeGreaterThan(10);
  const missed = files.filter(
    ({ f, text }) =>
      ![...TABLES, ...HANDS_ON].some((n) => f.endsWith(n)) && !MAKES_SMALLER.test(text),
  );
  expect(missed.map(({ f }) => f)).toEqual([]);
});
