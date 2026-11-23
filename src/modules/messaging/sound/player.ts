"use client";
// Plays the built-in sounds, and remembers per device whether this person wants them (DL-175).
//
// Browsers only let a page make sound after the person has tapped or clicked on it once since it
// loaded. So: the person switches "Sound on this device" on once (remembered in this browser);
// after each page load the first tap or click anywhere quietly unlocks sound; until then a
// sound that is due cannot play, and the alert on screen still shows.

import { SOUNDS, volumeGain, type SoundKey } from "./sounds";

const PREF_KEY = "homedesk.leadSound";

type Ctx = AudioContext;
let ctx: Ctx | null = null;

function audio(): Ctx | null {
  if (typeof window === "undefined") return null;
  const AC =
    window.AudioContext ??
    (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
  if (!AC) return null;
  ctx ??= new AC();
  return ctx;
}

/** Whether this browser can make sound at all. */
export function soundSupported(): boolean {
  return (
    typeof window !== "undefined" &&
    Boolean(
      window.AudioContext ??
      (window as unknown as { webkitAudioContext?: unknown }).webkitAudioContext,
    )
  );
}

/** The person's choice for this device: "on", "off", or null when never asked. */
export function deviceSoundPref(): "on" | "off" | null {
  try {
    const v = window.localStorage.getItem(PREF_KEY);
    return v === "on" || v === "off" ? v : null;
  } catch {
    return null;
  }
}

export function setDeviceSoundPref(on: boolean): void {
  try {
    window.localStorage.setItem(PREF_KEY, on ? "on" : "off");
  } catch {
    // Private windows may refuse storage; the choice then lasts until the page closes.
  }
  if (on) void unlock();
}

/** Lets sound play from now on; must run inside a tap or click. */
export async function unlock(): Promise<boolean> {
  const c = audio();
  if (!c) return false;
  if (c.state !== "running") {
    try {
      await c.resume();
    } catch {
      return false;
    }
  }
  return c.state === "running";
}

/** Whether a sound could play right now without a tap first. */
export const soundUnlocked = () => ctx?.state === "running";

/** Unlocks sound on the first tap, click or key press after the page loads. */
export function unlockOnFirstGesture(): () => void {
  const go = () => {
    void unlock();
    remove();
  };
  const remove = () => {
    window.removeEventListener("pointerdown", go);
    window.removeEventListener("keydown", go);
  };
  window.addEventListener("pointerdown", go);
  window.addEventListener("keydown", go);
  return remove;
}

/** Plays a sound at a volume of 10 to 100. Returns false when the browser would not play it. */
export function playSound(key: SoundKey, volumePercent: number): boolean {
  const c = audio();
  if (!c || c.state !== "running") return false;
  const master = c.createGain();
  master.gain.value = volumeGain(volumePercent);
  master.connect(c.destination);
  const t0 = c.currentTime + 0.02;
  for (const note of SOUNDS[key]) {
    const osc = c.createOscillator();
    const g = c.createGain();
    osc.type = note.wave;
    osc.frequency.setValueAtTime(note.f, t0 + note.at);
    if (note.to) osc.frequency.linearRampToValueAtTime(note.to, t0 + note.at + note.len);
    // A quick rise and a gentle fade, so notes do not click.
    g.gain.setValueAtTime(0.0001, t0 + note.at);
    g.gain.exponentialRampToValueAtTime(note.gain, t0 + note.at + 0.01);
    g.gain.exponentialRampToValueAtTime(0.0001, t0 + note.at + note.len);
    osc.connect(g);
    g.connect(master);
    osc.start(t0 + note.at);
    osc.stop(t0 + note.at + note.len + 0.05);
  }
  return true;
}
