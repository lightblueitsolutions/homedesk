import "server-only";
import { deliverDueEmails } from "./email-alerts";
import { deliverDuePushes } from "./push";

/**
 * The outside half of the one dispatcher (standard 6.1 §11.1; DL-3526). The database half,
 * app.notify, writes the bell and decides each channel inside the save; this sends what it
 * queued, after the save. Channels run side by side with Promise.allSettled: one failing never
 * stops the other, and nothing here can fail the person's action.
 */
export async function deliverDueAlerts(
  tenantId: string | null,
): Promise<{ push: number; email: number }> {
  const [push, email] = await Promise.allSettled([
    deliverDuePushes(tenantId),
    deliverDueEmails(tenantId),
  ]);
  return {
    push: push.status === "fulfilled" ? push.value : 0,
    email: email.status === "fulfilled" ? email.value : 0,
  };
}
