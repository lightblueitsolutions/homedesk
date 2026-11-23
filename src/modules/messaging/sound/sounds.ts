// The built-in pending lead sounds (DL-170). Each one is made in the browser with the Web Audio
// API from the notes below: no audio files, nothing fetched from outside, nothing to license.
// The keys must match the database check on workspaces.pending_sound.

export type Wave = "sine" | "triangle" | "square" | "sawtooth";

/** One note: frequency in Hz, start and length in seconds, wave shape, loudness 0 to 1. */
export interface Note {
  f: number;
  at: number;
  len: number;
  wave: Wave;
  gain: number;
  /** Optional frequency to slide to by the end of the note (sirens, rising tones). */
  to?: number;
}

export const SOUND_KEYS = [
  "chime",
  "bell",
  "ding",
  "double_ping",
  "marimba",
  "xylophone",
  "doorbell",
  "rising",
  "beacon",
  "alarm",
  "siren",
  "soft_pulse",
] as const;
export type SoundKey = (typeof SOUND_KEYS)[number];

export const DEFAULT_SOUND: SoundKey = "chime";

export const isSoundKey = (v: unknown): v is SoundKey =>
  typeof v === "string" && (SOUND_KEYS as readonly string[]).includes(v);

const n = (f: number, at: number, len: number, wave: Wave, gain: number, to?: number): Note =>
  to === undefined ? { f, at, len, wave, gain } : { f, at, len, wave, gain, to };

/** The notes of each sound. Every sound lasts under 2 seconds. */
export const SOUNDS: Record<SoundKey, Note[]> = {
  // Three rising notes, soft and clear.
  chime: [
    n(784, 0, 0.5, "sine", 0.6),
    n(988, 0.15, 0.5, "sine", 0.55),
    n(1175, 0.3, 0.7, "sine", 0.5),
  ],
  // A struck bell with an overtone.
  bell: [n(880, 0, 1.4, "sine", 0.6), n(1760, 0, 0.9, "sine", 0.2), n(2640, 0, 0.5, "sine", 0.1)],
  // One short high note.
  ding: [n(1318, 0, 0.6, "sine", 0.7)],
  // Two quick pings.
  double_ping: [n(1568, 0, 0.18, "sine", 0.7), n(1568, 0.25, 0.25, "sine", 0.7)],
  // A wooden four-note run.
  marimba: [
    n(523, 0, 0.25, "triangle", 0.7),
    n(659, 0.12, 0.25, "triangle", 0.7),
    n(784, 0.24, 0.25, "triangle", 0.7),
    n(1047, 0.36, 0.45, "triangle", 0.7),
  ],
  // A bright falling run.
  xylophone: [
    n(2093, 0, 0.15, "triangle", 0.6),
    n(1568, 0.1, 0.15, "triangle", 0.6),
    n(1319, 0.2, 0.15, "triangle", 0.6),
    n(1047, 0.3, 0.35, "triangle", 0.6),
  ],
  // Ding-dong.
  doorbell: [n(659, 0, 0.6, "sine", 0.7), n(523, 0.45, 0.9, "sine", 0.7)],
  // A sweep upwards, like a question.
  rising: [n(440, 0, 0.6, "sine", 0.6, 1320)],
  // Three even beeps, like a monitor.
  beacon: [
    n(1000, 0, 0.12, "square", 0.25),
    n(1000, 0.3, 0.12, "square", 0.25),
    n(1000, 0.6, 0.12, "square", 0.25),
  ],
  // Fast urgent beeps.
  alarm: [
    n(1400, 0, 0.1, "square", 0.3),
    n(1400, 0.15, 0.1, "square", 0.3),
    n(1400, 0.3, 0.1, "square", 0.3),
    n(1400, 0.45, 0.1, "square", 0.3),
    n(1400, 0.6, 0.1, "square", 0.3),
  ],
  // Up and down twice.
  siren: [
    n(700, 0, 0.45, "sawtooth", 0.2, 1200),
    n(1200, 0.45, 0.45, "sawtooth", 0.2, 700),
    n(700, 0.9, 0.45, "sawtooth", 0.2, 1200),
  ],
  // A low gentle pulse, for quiet rooms.
  soft_pulse: [n(392, 0, 0.35, "sine", 0.5), n(392, 0.45, 0.35, "sine", 0.4)],
};

/** How long a sound lasts, in seconds. */
export const soundLength = (key: SoundKey) => Math.max(...SOUNDS[key].map((x) => x.at + x.len));

/** Volume as the database keeps it (10 to 100), as a 0 to 1 gain; anything else is clamped. */
export const volumeGain = (percent: number) =>
  Math.min(100, Math.max(10, Number.isFinite(percent) ? percent : 80)) / 100;

/** Interval choices for the repeating ping, in minutes (the database allows 1 to 120). */
export const REPEAT_MINUTES = [1, 2, 3, 4, 5, 10, 15, 20, 30, 45, 60, 90, 120] as const;
export const isRepeatMinutes = (v: unknown): v is number =>
  typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 120;
