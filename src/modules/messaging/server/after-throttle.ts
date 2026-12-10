/** How long one server waits before it runs a company's bell after-work again (DL-2831). */
export const AFTER_EVERY_MS = 15_000;

const lastAfter = new Map<string, number>();

/**
 * True when this company's bell after-work (releasing due announcements, sending due pushes) has
 * not run on this server in the last 15 seconds. Every open screen asks the bell every 20 seconds;
 * without this, ten open screens ran the same work ten times. The work is safe to run at any time,
 * so a second server running it too does no harm.
 */
export function afterWorkDue(tenantId: string, now = Date.now()): boolean {
  const last = lastAfter.get(tenantId);
  if (last !== undefined && now - last < AFTER_EVERY_MS && now >= last) return false;
  lastAfter.set(tenantId, now);
  if (lastAfter.size > 1000) lastAfter.delete(lastAfter.keys().next().value!);
  return true;
}
