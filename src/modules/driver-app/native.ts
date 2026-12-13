"use client";

import { Capacitor, registerPlugin } from "@capacitor/core";
import type { PermissionState } from "./model";

// The bridge to the Android app's own tracker (android/app/.../TrackerPlugin.java). In a normal
// browser none of this runs: isDriverApp() is false and the field screens share location as before.

export type TrackerStatus = { running: boolean; jobId: string | null; queued: number };
export type TrackerPermission = {
  location: PermissionState;
  notifications: "granted" | "denied" | "prompt";
};

interface HomeDeskTracker {
  permission(): Promise<TrackerPermission>;
  requestLocation(): Promise<TrackerPermission>;
  requestBackground(): Promise<TrackerPermission>;
  requestNotifications(): Promise<TrackerPermission>;
  openSettings(): Promise<void>;
  start(options: {
    pass: string;
    jobId: string;
    uploadUrl: string;
    intervalSeconds: number;
    notificationTitle: string;
    notificationText: string;
  }): Promise<TrackerStatus>;
  stop(options: { discardQueue: boolean }): Promise<TrackerStatus>;
  status(): Promise<TrackerStatus>;
}

const tracker = registerPlugin<HomeDeskTracker>("HomeDeskTracker");

/** True inside the Android driver app (with its tracker), false in any browser. */
export function isDriverApp(): boolean {
  try {
    return Capacitor.isNativePlatform() && Capacitor.isPluginAvailable("HomeDeskTracker");
  } catch {
    return false;
  }
}

export async function trackerPermission(): Promise<TrackerPermission | null> {
  if (!isDriverApp()) return null;
  try {
    return await tracker.permission();
  } catch {
    return null;
  }
}

export const requestLocation = () => tracker.requestLocation();
export const requestBackground = () => tracker.requestBackground();
export const requestNotifications = () => tracker.requestNotifications();
export const openSettings = () => tracker.openSettings();

export async function startTracker(options: Parameters<HomeDeskTracker["start"]>[0]) {
  return tracker.start(options);
}

/** Stops tracking. discardQueue: also forget unsent points (sign-out), else keep sending them. */
export async function stopTracker(discardQueue: boolean): Promise<void> {
  if (!isDriverApp()) return;
  try {
    await tracker.stop({ discardQueue });
  } catch {
    // The app is closing or the tracker already stopped: nothing to do.
  }
}

export async function trackerStatus(): Promise<TrackerStatus | null> {
  if (!isDriverApp()) return null;
  try {
    return await tracker.status();
  } catch {
    return null;
  }
}
