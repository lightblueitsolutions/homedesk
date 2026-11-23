import { describe, expect, it } from "vitest";
import { readFileSync } from "node:fs";
import {
  REPEAT_MINUTES,
  SOUNDS,
  SOUND_KEYS,
  isRepeatMinutes,
  isSoundKey,
  soundLength,
  volumeGain,
} from "./sounds";
import { soundToPlay } from "../model";

describe("built-in pending lead sounds (DL-175)", () => {
  it("offers at least 10 different sounds", () => {
    expect(SOUND_KEYS.length).toBeGreaterThanOrEqual(10);
    const shapes = new Set(SOUND_KEYS.map((k) => JSON.stringify(SOUNDS[k])));
    expect(shapes.size).toBe(SOUND_KEYS.length);
  });

  it("uses exactly the sounds the database allows", () => {
    const sql = readFileSync(
      "supabase/migrations/20261123231000_p1_messaging_lead_sound.sql",
      "utf8",
    );
    const listed = [...sql.matchAll(/'([a-z_]+)'/g)].map((m) => m[1]).filter(isSoundKey);
    expect(new Set(listed)).toEqual(new Set(SOUND_KEYS));
  });

  it("every sound is short and has a name on screen", async () => {
    const { en } = await import("@/locales/en/index.generated");
    const names = (en.messaging as unknown as { sound: { names: Record<string, string> } }).sound
      .names;
    for (const k of SOUND_KEYS) {
      expect(soundLength(k)).toBeLessThan(2);
      expect(names[k]).toBeTruthy();
    }
  });

  it("volume is kept between 10% and 100%", () => {
    expect(volumeGain(80)).toBe(0.8);
    expect(volumeGain(0)).toBe(0.1);
    expect(volumeGain(500)).toBe(1);
    expect(volumeGain(Number.NaN)).toBe(0.8);
  });

  it("the repeat can be every 1 minute, up to 120", () => {
    expect(REPEAT_MINUTES[0]).toBe(1);
    expect(REPEAT_MINUTES).toEqual(expect.arrayContaining([1, 2, 3, 4, 5]));
    expect(isRepeatMinutes(1)).toBe(true);
    expect(isRepeatMinutes(0)).toBe(false);
    expect(isRepeatMinutes(121)).toBe(false);
    expect(isRepeatMinutes(2.5)).toBe(false);
  });
});

describe("which sound the bell plays", () => {
  const item = (id: string, over: Record<string, unknown> = {}) => ({
    id,
    event_key: "jobs.pending_lead_waiting",
    params: {},
    link_path: "/jobs/x",
    created_at: "2026-11-23T05:00:00Z",
    read_at: null,
    sound: { key: "siren", volume: 60 },
    ...over,
  });

  it("nothing on the first load: old leads do not ring when a page opens", () => {
    expect(soundToPlay([item("a")], null)).toBeNull();
  });

  it("a new pending lead or a reminder rings its workspace's sound, once per check", () => {
    const seen = new Set(["a"]);
    expect(
      soundToPlay([item("b"), item("c", { sound: { key: "bell", volume: 30 } }), item("a")], seen),
    ).toEqual({
      key: "siren",
      volume: 60,
    });
    expect(soundToPlay([item("d", { event_key: "jobs.pending_lead_reminder" })], seen)).toEqual({
      key: "siren",
      volume: 60,
    });
  });

  it("silent when the workspace switched sound off, or for other notices, or read ones", () => {
    const seen = new Set<string>();
    expect(soundToPlay([item("b", { sound: null })], seen)).toBeNull();
    expect(soundToPlay([item("b", { event_key: "jobs.new_job" })], seen)).toBeNull();
    expect(soundToPlay([item("b", { read_at: "2026-11-23T05:01:00Z" })], seen)).toBeNull();
    expect(soundToPlay([item("b", { sound: { key: "trumpet", volume: 60 } })], seen)).toBeNull();
  });
});
