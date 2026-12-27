"use client";

import { useSyncExternalStore } from "react";
import { isMakingPhoto, onMakingPhoto } from "./fit-photo";

/**
 * True while a photo is being made smaller, which takes a moment on a phone. The page's own Save and
 * Add buttons wait for it, so a photo just taken is never left out of what is saved (DL-6230).
 */
export const useMakingPhoto = (): boolean =>
  useSyncExternalStore(onMakingPhoto, isMakingPhoto, () => false);
