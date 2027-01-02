import { t } from "@/core/i18n";
import { toast } from "@/core/ui/toast";
import { laterCode } from "@/core/ui/later-code";
import { dropSavedOrders } from "@/modules/offline/leave";
import { postJson } from "./post";

const offline = laterCode(() => import("@/modules/offline/sync"), true);

/** As long as leaving waits for the offline code. It is normally there before anyone leaves. */
const WAIT_MS = 4_000;

/**
 * Before the person leaves: offline work is sent and the saved orders leave this device (DL-1579).
 * That code comes after the page (DL-6240). When it does not come, or not in time, the saved orders go
 * all the same, and changes that wait to be sent stay for this person's next sign-in.
 */
export async function leaveDevice(): Promise<void> {
  const sync = await Promise.race([
    offline.get().catch(() => null),
    new Promise<null>((done) => setTimeout(done, WAIT_MS, null)),
  ]);
  if (sync) await sync.prepareSignOut();
  else await dropSavedOrders();
}

/**
 * Sign out, from every place that offers it. Offline work is sent first and the saved orders leave
 * this device (DL-1579). Then the session ends on the server. When that did not get through (no
 * connection), the person is still signed in: the page stays and says so, instead of the browser's
 * own error page, and the answer is false (DL-6237).
 */
export async function signOutHere(signInPath: string): Promise<boolean> {
  await leaveDevice();
  const r = await postJson("/api/auth/sign-out", { reason: "signed_out" });
  if (r.status === 0 || r.status >= 500) {
    toast.error(t("access.session.stillSignedIn"));
    return false;
  }
  window.location.replace(`${signInPath}?reason=signed_out`);
  return true;
}
