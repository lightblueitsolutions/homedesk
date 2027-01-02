// Writes grouping.generated.ts: how numbers of the countries a company can choose
// (public.region_countries) are grouped for reading. Run it after an update of libphonenumber-js:
//   node src/core/phone/make-grouping.ts
// A test fails when the file no longer says what the library says (grouping.test.ts).
import fs from "node:fs";
import metadata from "libphonenumber-js/metadata.min.json";

/** The calling codes of public.region_countries. */
export const CODES =
  "91 971 966 974 968 965 973 94 880 977 92 960 65 60 62 63 66 44 353 49 33 31 41 1 61 64 27 254 234 20";

/** Per code: [the number's shape, how it is written, what it starts with]. */
type Format = readonly [string, string, string[]?, unknown?, unknown?, string?];

export function grouping(): Record<string, string[][]> {
  return Object.fromEntries(
    CODES.split(" ").map((code) => {
      const { countries, country_calling_codes: codes } = metadata as unknown as {
        countries: Record<string, readonly unknown[]>;
        country_calling_codes: Record<string, string[]>;
      };
      const formats = countries[codes[code]![0]!]![4] as readonly Format[];
      return [
        code,
        formats.map(([shape, format, starts, , , international]) => [
          shape,
          // Written for the world: spaces only.
          (international || format).replace(/[-().]+/g, " ").trim(),
          ...(starts ? [starts.at(-1)!] : []),
        ]),
      ];
    }),
  );
}

export const text = () => `// Written by make-grouping.ts from libphonenumber-js. Do not edit.
// prettier-ignore
export const GROUPING: Record<string, readonly (readonly string[])[]> = ${JSON.stringify(grouping())};
`;

if (process.argv[1] === import.meta.filename)
  fs.writeFileSync(new URL("./grouping.generated.ts", import.meta.url), text());
