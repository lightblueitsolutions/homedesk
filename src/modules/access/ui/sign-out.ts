import { t } from "@/core/i18n";
import { toast } from "@/core/ui/toast";
import { prepareSignOut } from "@/modules/offline/sync";
import { postJson } from "./post";

/**
 * Sign out, from every place that offers it. Offline work is sent first and the saved orders leave
 * this device (DL-1579). Then the session ends on the server. When that did not get through (no
 * connection), the person is still signed in: the page stays and says so, instead of the browser's
 * own error page, and the answer is false (DL-6237).
 */
export async function signOutHere(signInPath: string): Promise<boolean> {
  await prepareSignOut();
  const r = await postJson("/api/auth/sign-out", { reason: "signed_out" });
  if (r.status === 0 || r.status >= 500) {
    toast.error(t("access.session.stillSignedIn"));
    return false;
  }
  window.location.replace(`${signInPath}?reason=signed_out`);
  return true;
}
