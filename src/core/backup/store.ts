import "server-only";
// Where the copies are kept: one private store, away from the database (DL-5230). Kept small so that
// the place can change without touching the backup itself.
import { Readable } from "node:stream";
import type { ReadableStream } from "node:stream/web";
import { del, get, list, put } from "@vercel/blob";

export interface BackupStore {
  /** days: the store removes the copy by itself after that long. Without it the copy stays. */
  save(place: string, data: Readable, days?: number): Promise<void>;
  open(place: string): Promise<Readable>;
  /** Every place under a folder that holds something. */
  list(folder: string): Promise<string[]>;
  remove(places: string[]): Promise<void>;
}

export function blobStore(token: string): BackupStore {
  return {
    async save(place, data, days) {
      await put(place, data, {
        access: "private",
        token,
        contentType: "application/octet-stream",
        addRandomSuffix: false,
        allowOverwrite: true,
        multipart: true,
        ...(days ? { ttlDays: days } : {}),
      });
    },
    async open(place) {
      const got = await get(place, { access: "private", token, useCache: false });
      if (!got?.stream) throw new Error("backup_not_in_store");
      return Readable.fromWeb(got.stream as ReadableStream);
    },
    async list(folder) {
      const found: string[] = [];
      let cursor: string | undefined;
      do {
        const page = await list({ prefix: folder, token, cursor, limit: 1000 });
        for (const b of page.blobs) if (b.size > 0) found.push(b.pathname);
        cursor = page.hasMore ? page.cursor : undefined;
      } while (cursor);
      return found;
    },
    async remove(places) {
      if (places.length > 0) await del(places, { token });
    },
  };
}
