"use client";

import { useEffect, useState } from "react";
import { t } from "@/core/i18n";
import { dropShell } from "../leave";
import { listQueue, wipe } from "../store";

/**
 * On the sign-in screen and the "Subscription suspended" page: whoever was signed in on this phone
 * is not any more (signed out, timed out, or the session ended elsewhere), so the jobs saved for
 * offline use and the offline screen are removed. Changes not yet sent stay for their own person
 * (DL-1579). Only how many there are is said, never what or whose, so nobody thinks that the money
 * they typed is gone (DL-5264). Shows nothing when nothing waits.
 */
export function OfflineWipe({ when = "signIn" }: { when?: "signIn" | "suspended" }) {
  const [kept, setKept] = useState(0);
  useEffect(() => {
    void wipe(false);
    void dropShell();
    void listQueue().then((all) => setKept(all.length));
  }, []);
  return kept ? (
    <p className="auth-note" role="status">
      {t(`offline.kept.${when}`, { count: kept })}
    </p>
  ) : null;
}
