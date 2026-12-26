// Opens a saved data file and counts its rows, without a database. Used every night on the file just
// saved, and by scripts/restore-backup.mjs before it loads anything (DL-5234).
import { Writable, type Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { createGunzip } from "node:zlib";
// The ending is written out so that plain Node can read this file too (scripts/restore-backup.mjs).
import { openStream, type Keyring } from "./seal.ts";

export async function countRows(
  file: Readable,
  keys: Keyring,
  place: string,
): Promise<Record<string, number>> {
  const counted: Record<string, number> = {};
  let table: string | null = null;
  let rest = "";
  let last = "";
  await pipeline(
    file,
    openStream(keys, place),
    createGunzip(),
    new Writable({
      write(chunk: Buffer, _enc, done) {
        // One byte is one letter here, so a line cannot be split inside a letter.
        const lines = (rest + chunk.toString("latin1")).split("\n");
        rest = lines.pop()!;
        for (const line of lines) {
          last = line;
          if (table !== null) {
            if (line === "\\.") table = null;
            else counted[table] = (counted[table] ?? 0) + 1;
            continue;
          }
          const m = /^COPY (\S+) \(.*\) FROM stdin;$/.exec(line);
          if (m) counted[(table = m[1]!.replaceAll('"', ""))] = 0;
        }
        done();
      },
    }),
  );
  if (last !== "COMMIT;" || rest !== "") throw new Error("backup_cut_short");
  return counted;
}

/** The tables whose number of rows is not the same on both sides. */
export function differences(a: Record<string, number>, b: Record<string, number>): string[] {
  return [...new Set([...Object.keys(a), ...Object.keys(b)])].filter((t) => a[t] !== b[t]).sort();
}
