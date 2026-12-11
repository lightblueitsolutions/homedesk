"use client";

import { useEffect } from "react";
import { startEarlyInputReplay, type EarlyInputState } from "./early-input";

/**
 * Root-layout companion of EARLY_INPUT_SCRIPT: once React is live on the page, hands it whatever
 * was typed, picked or submitted before it was (DL-3000). Renders nothing.
 */
export function EarlyInputKeeper() {
  useEffect(
    () => startEarlyInputReplay(window as Window & { __hdEarlyInput?: EarlyInputState }),
    [],
  );
  return null;
}
