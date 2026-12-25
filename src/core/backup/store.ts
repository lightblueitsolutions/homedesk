import "server-only";
// Where the copies are kept: one private store, away from the database (DL-5230). Kept small so that
// the place can change without touching the backup itself.
import { Readable } from "node:stream";
import type { ReadableStream } from "node:stream/web";
import { del, get, put } from "@vercel/blob";

export interface BackupStore {
  /** days: the store removes the copy by itself after that long. Without it the copy stays. */
  save(place: string, data: Readable, days?: number): Promise<void>;
  open(place: string): Promise<Readable>;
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
    async remove(places) {
      if (places.length > 0) await del(places, { token });
    },
  };
}
