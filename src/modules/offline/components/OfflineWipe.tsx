"use client";

import { useEffect } from "react";
import { wipe } from "../store";
import { dropShell } from "../sync";

/**
 * On the sign-in screen: whoever was signed in on this phone is not any more (signed out, timed
 * out, or the session ended elsewhere), so the jobs saved for offline use and the offline screen
 * are removed. Changes not yet sent stay, hidden, for their own person (DL-1579). Shows nothing.
 */
export function OfflineWipe() {
  useEffect(() => {
    void wipe(false);
    void dropShell();
  }, []);
  return null;
}
