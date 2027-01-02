import "server-only";
import { cache } from "react";
import { userClient } from "@/core/auth/supabase";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  parseAudience,
  parseMine,
  parseReadList,
  parseSent,
  type Audience,
  type MyAnnouncement,
  type ReadList,
  type SentAnnouncement,
} from "../model";

// Reads for the announcement screens. Each one is a database function that runs as the signed-in
// person, so the database decides what comes back: only what is addressed to them, and for a
// sender only what they may follow. A failed read shows an empty list, never another person's rows.

/** Announcements addressed to the signed-in person (banner and list). */
export async function loadMine(db: SupabaseClient): Promise<MyAnnouncement[]> {
  const { data, error } = await db.rpc("announcements_for_me");
  return error ? [] : parseMine(data);
}

/** The same, read once in a request: the banner and Home's panel both show them (DL-5752). */
export const myAnnouncements = cache(async () => loadMine(await userClient()));

/** Announcements the signed-in person may follow, with how many have read them. */
export async function loadSent(db: SupabaseClient): Promise<SentAnnouncement[]> {
  const { data, error } = await db.rpc("announcements_sent");
  return error ? [] : parseSent(data);
}

/** Who has read one announcement. Null when the person may not follow it. */
export async function loadReaders(db: SupabaseClient, id: string): Promise<ReadList | null> {
  const { data, error } = await db.rpc("announcements_readers", { p_announcement_id: id });
  return error ? null : parseReadList(data);
}

/** The branches and roles the signed-in person may address. Null when they may not send. */
export async function loadAudience(db: SupabaseClient): Promise<Audience | null> {
  const { data, error } = await db.rpc("announcements_audience");
  return error ? null : parseAudience(data);
}
