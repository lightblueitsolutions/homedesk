/**
 * One-time keys (idempotency keys, standard 1.3). The screen makes one key per user action and
 * sends it with every try of that action; the database saves once per key and answers a repeat
 * with the first answer (public.keyed_action, keyed_write, keyed_rpc; DL-2400).
 */
const KEY = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** A new one-time key (a random UUID, lower case). */
export function newRequestKey(): string {
  return crypto.randomUUID().toLowerCase();
}

/** Is this a one-time key the database accepts? */
export function isRequestKey(v: unknown): v is string {
  return typeof v === "string" && KEY.test(v);
}

/**
 * A key of its own for each database save inside one user action, made from the action's key
 * (the same action again gives the same keys). Same result as partKey in ./server, for code that
 * may also load in the browser.
 */
export async function partKeyOf(requestKey: string, part: string): Promise<string> {
  const bytes = new Uint8Array(
    await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`${requestKey}:${part}`)),
  );
  const h = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-8${h.slice(13, 16)}-${(
    (parseInt(h.slice(16, 18), 16) & 0x3f) |
    0x80
  )
    .toString(16)
    .padStart(2, "0")}${h.slice(18, 20)}-${h.slice(20, 32)}`;
}
