import "server-only";
// The list that is saved with each night's copy: what the copy holds (DL-5231).
import { buffer } from "node:stream/consumers";
import { pipeline } from "node:stream/promises";
import type { Contents } from "./dump";
import { openStream, type Keyring } from "./seal";
import type { BackupStore } from "./store";

export const contentsPlace = (folder: string) => `${folder}/contents.json.hdb`;

export async function readContents(
  store: BackupStore,
  keys: Keyring,
  folder: string,
): Promise<Contents> {
  const place = contentsPlace(folder);
  const text = await pipeline(await store.open(place), openStream(keys, place), (s) => buffer(s));
  return JSON.parse(text.toString()) as Contents;
}
