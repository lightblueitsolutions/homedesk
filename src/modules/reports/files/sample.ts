import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import type { Cell, FileDocument, Sink } from "./document";

// A made-up report for the tests of the three writers.

export const SAMPLE_FORMATS = bindFormats(FALLBACK_REGIONAL);

export const SAMPLE_ROWS: Cell[][] = [
  ["PD-1", "Anil", 1250.5, "2026-12-24", '=HYPERLINK("http://x")'],
  ["PD-2", "അനിൽ കുമാർ", "-250.00", "2026-12-23", "+919700009501"],
  ["PD-3", "अनिल कुमार", null, "2026-12-22", 'Line one\nline "two", end'],
];

export function sampleDocument(over: Partial<FileDocument> = {}): FileDocument {
  return {
    company: "Demo Healthcare",
    title: "Collections",
    lines: ["1 Dec 2026 to 24 Dec 2026, all day", "Location: Central, أحمد علي, @cmd", "@cmd"],
    note: "What was received.",
    sections: [
      {
        columns: [
          { label: "Order", type: "text" },
          { label: "Name", type: "text" },
          { label: "Amount", type: "money" },
          { label: "Day", type: "date" },
          { label: "Note", type: "text" },
        ],
        rows: [SAMPLE_ROWS.slice(0, 2), SAMPLE_ROWS.slice(2)],
        totals: [null, null, 1000.5, null, null],
        count: 3,
      },
    ],
    words: {
      total: "Total",
      rows: (n) => `${n} rows`,
      pageOf: (p) => `Page ${p} of`,
      empty: "Nothing in this period.",
      hour: "h",
      minute: "min",
    },
    ...over,
  };
}

/** Everything a writer sends, as one piece. */
export async function collect(write: (sink: Sink) => Promise<unknown>): Promise<Uint8Array> {
  const parts: Uint8Array[] = [];
  await write((b) => {
    parts.push(Uint8Array.from(b));
  });
  return new Uint8Array(Buffer.concat(parts));
}
