import { crc32, createDeflateRaw } from "node:zlib";
import type { Sink } from "./document";

// A zip file written straight through: each part is packed while it is made, so a large sheet is
// never in memory. An Excel file is such a zip.

const u16 = (n: number) => [n & 255, (n >>> 8) & 255];
const u32 = (n: number) => [n & 255, (n >>> 8) & 255, (n >>> 16) & 255, (n >>> 24) & 255];
/** 1 January 1980, the first day a zip can name: the same report gives the same bytes. */
const STAMP = [...u16(0), ...u16(33)];

interface Entry {
  name: Uint8Array;
  crc: number;
  packed: number;
  plain: number;
  at: number;
  /** 8: packed. 0: as it is, for a photo that is packed already. */
  method: 0 | 8;
}

export class ZipWriter {
  private readonly entries: Entry[] = [];
  private at = 0;
  constructor(private readonly sink: Sink) {}

  /** Bytes written so far. */
  get size() {
    return this.at;
  }
  get parts() {
    return this.entries.length;
  }

  private async send(bytes: Uint8Array) {
    this.at += bytes.length;
    await this.sink(bytes);
  }

  /** Adds one part. `write` gets a function that takes its text piece by piece. */
  async add(name: string, write: (text: (s: string) => Promise<void>) => Promise<void>) {
    const entry: Entry = {
      name: new TextEncoder().encode(name),
      crc: 0,
      packed: 0,
      plain: 0,
      at: this.at,
      method: 8,
    };
    // Bit 3: the sizes come after the part. Bit 11: the name is UTF-8.
    await this.send(
      Uint8Array.from([
        0x50,
        0x4b,
        3,
        4,
        ...u16(20),
        ...u16(0x0808),
        ...u16(8),
        ...STAMP,
        ...u32(0),
        ...u32(0),
        ...u32(0),
        ...u16(entry.name.length),
        ...u16(0),
        ...entry.name,
      ]),
    );
    const pack = createDeflateRaw({ level: 6 });
    const out = (async () => {
      for await (const chunk of pack as AsyncIterable<Buffer>) {
        entry.packed += chunk.length;
        await this.send(chunk);
      }
    })();
    // A failure while sending must not leave the writer below waiting for room for ever.
    const failed = new Promise<never>((_, no) => out.catch(no));
    failed.catch(() => {});
    try {
      await write(async (s) => {
        const b = Buffer.from(s, "utf8");
        entry.crc = crc32(b, entry.crc);
        entry.plain += b.length;
        if (!pack.write(b))
          await Promise.race([new Promise((yes) => pack.once("drain", yes)), failed]);
      });
    } catch (e) {
      pack.destroy();
      throw e;
    }
    pack.end();
    await out;
    await this.send(
      Uint8Array.from([
        0x50,
        0x4b,
        7,
        8,
        ...u32(entry.crc),
        ...u32(entry.packed),
        ...u32(entry.plain),
      ]),
    );
    this.entries.push(entry);
  }

  /** Adds one file as it is. */
  async addBytes(name: string, bytes: Uint8Array) {
    const entry: Entry = {
      name: new TextEncoder().encode(name),
      crc: crc32(bytes),
      packed: bytes.length,
      plain: bytes.length,
      at: this.at,
      method: 0,
    };
    await this.send(
      Uint8Array.from([
        0x50,
        0x4b,
        3,
        4,
        ...u16(20),
        ...u16(0x0800),
        ...u16(0),
        ...STAMP,
        ...u32(entry.crc),
        ...u32(entry.packed),
        ...u32(entry.plain),
        ...u16(entry.name.length),
        ...u16(0),
        ...entry.name,
      ]),
    );
    await this.send(bytes);
    this.entries.push(entry);
  }

  async end() {
    const from = this.at;
    for (const e of this.entries)
      await this.send(
        Uint8Array.from([
          0x50,
          0x4b,
          1,
          2,
          ...u16(20),
          ...u16(20),
          ...u16(e.method === 8 ? 0x0808 : 0x0800),
          ...u16(e.method),
          ...STAMP,
          ...u32(e.crc),
          ...u32(e.packed),
          ...u32(e.plain),
          ...u16(e.name.length),
          ...u16(0),
          ...u16(0),
          ...u16(0),
          ...u16(0),
          ...u32(0),
          ...u32(e.at),
          ...e.name,
        ]),
      );
    const size = this.at - from;
    const n = this.entries.length;
    await this.send(
      Uint8Array.from([
        0x50,
        0x4b,
        5,
        6,
        ...u16(0),
        ...u16(0),
        ...u16(n),
        ...u16(n),
        ...u32(size),
        ...u32(from),
        ...u16(0),
      ]),
    );
  }
}
