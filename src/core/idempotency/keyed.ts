import { newRequestKey } from "./key";
import { wentToSignIn } from "@/core/ui/ended-sign-in";

/**
 * Gives a save its one-time key, once per user action (standard 1.3, DL-2402).
 *
 * `keyed(save)` returns the same save without its last argument (the key). The key is made when
 * the person starts the action and is kept until the action is answered:
 *  - a second tap with the same values while the first is still on its way sends the SAME key, so
 *    the database saves once and answers both taps with the first answer;
 *  - when the call fails before any answer arrives (the network dropped), the key is kept, so
 *    trying again with the same values cannot save twice either;
 *  - an answer that does not know what happened ("failed") keeps the key as well;
 *  - once a clear answer arrives (saved, or refused for a reason), the next tap is a new action
 *    with a new key.
 * The same values to a different save never share a key: `name` tells the saves of a page apart
 * ("PayoutsScreen.approve").
 */
type Entry = { key: string; isLost: boolean };
type Pending = Map<string, Entry>;

/**
 * By the page and the save's name, never by the function itself: a page that is read again gives its
 * parts new functions for the same saves, and a key that was kept for a lost answer would be gone
 * just when the connection came back.
 */
const pendingBySave = new Map<string, Pending>();

const pendingOf = (name: string): Pending => {
  const place = `${typeof window === "undefined" ? "" : window.location.pathname}\u0000${name}`;
  let pending = pendingBySave.get(place);
  if (!pending) {
    pending = new Map();
    pendingBySave.set(place, pending);
  }
  return pending;
};

const recordsIn = (print: string): string =>
  [...new Set(print.toLowerCase().match(/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}/g))]
    .sort()
    .join();

/**
 * Saved: this action is over, and so are earlier tries about the same record that got no answer. The
 * first value chosen again is then a new wish, not that old press, which would change nothing.
 */
function saved(pending: Pending, print: string): void {
  const about = recordsIn(print);
  for (const [other, entry] of pending)
    if (other === print || (entry.isLost && recordsIn(other) === about)) pending.delete(other);
}

/** The values of one tap, in a stable order, so two taps with the same values match. */
export function fingerprint(values: unknown[]): string {
  return JSON.stringify(values, (_k, v: unknown) =>
    v && typeof v === "object" && !Array.isArray(v)
      ? Object.fromEntries(
          Object.entries(v as Record<string, unknown>).sort(([a], [b]) => (a < b ? -1 : 1)),
        )
      : v,
  );
}

/** Drops the last element of a tuple type (the key). */
type WithoutLast<T extends unknown[]> = T extends [...infer Head, unknown] ? Head : never;

export function keyed<F extends (...args: never[]) => Promise<unknown>>(
  save: F,
  name: string,
): (...args: WithoutLast<Parameters<F>>) => ReturnType<F> {
  return ((...args: unknown[]) => {
    const pending = pendingOf(name);
    const print = fingerprint(args);
    const entry = pending.get(print) ?? { key: newRequestKey(), isLost: false };
    pending.set(print, entry);
    return (save as unknown as (...a: unknown[]) => Promise<unknown>)(...args, entry.key).then(
      (answer) => {
        if (mayHaveArrived(answer)) entry.isLost = true;
        else if ((answer as { ok?: unknown } | null)?.ok === false) {
          if (pending.get(print) === entry) pending.delete(print);
        } else saved(pending, print);
        return answer;
      },
      (failure: unknown) => {
        // No answer arrived: keep the key so the retry of this action cannot save twice.
        entry.isLost = true;
        throw failure;
      },
    );
  }) as unknown as (...args: WithoutLast<Parameters<F>>) => ReturnType<F>;
}

/** What a screen is told when no answer came back. All spellings, because the modules use both. */
export const NO_ANSWER = {
  ok: false,
  error: "no_connection",
  errorKey: "no_connection",
  errors: ["no_connection"],
} as const;

/** Next.js moves to another page by throwing: that is an answer, not a lost connection. */
const isMove = (failure: unknown) =>
  String((failure as { digest?: unknown } | null)?.digest ?? "").startsWith("NEXT_");

/**
 * The answer of one save, or "no_connection" when none came back (the connection dropped, the server
 * did not reply). The page stays, its buttons work again and the person reads why (DL-6225): every
 * module's `errors.no_connection` has the same words. For a save that carries its own key: keep that
 * key while `isUnanswered(answer)`, so that pressing again cannot save twice.
 */
export async function answered<R extends { ok: boolean }>(send: () => Promise<R>): Promise<R> {
  try {
    return await send();
  } catch (failure) {
    if (isMove(failure)) throw failure;
    await wentToSignIn();
    return NO_ANSWER as unknown as R;
  }
}

/** No answer came back, so the save may or may not have happened: the key must stay. */
export const isUnanswered = (answer: { ok: boolean }): boolean =>
  (answer as { error?: unknown }).error === NO_ANSWER.error;

/**
 * True when the save may have happened although the answer does not say so: none came, or the server
 * itself did not hear the end of it ("failed"). Its key and its values belong together until then.
 */
export function mayHaveArrived(answer: unknown): boolean {
  const { ok, error, errors } = (answer ?? {}) as {
    ok?: unknown;
    error?: unknown;
    errors?: unknown;
  };
  if (ok !== false) return false;
  const reasons = [error, ...(Array.isArray(errors) ? (errors as unknown[]) : [])];
  return reasons.includes(NO_ANSWER.error) || reasons.includes("failed");
}

/** `keyed` and `answered` in one: the key is made and kept here. */
export function keyedAnswer<F extends (...args: never[]) => Promise<{ ok: boolean }>>(
  save: F,
  name: string,
): (...args: WithoutLast<Parameters<F>>) => ReturnType<F> {
  const send = keyed(save, name) as unknown as (...args: unknown[]) => Promise<{ ok: boolean }>;
  return ((...args: unknown[]) => answered(() => send(...args))) as unknown as (
    ...args: WithoutLast<Parameters<F>>
  ) => ReturnType<F>;
}

/**
 * A save as the server gives it: the screen's own arguments, then the one-time key. On an object
 * of saves, every member; null and undefined stay as they are.
 */
export type WithKey<F> = F extends null | undefined
  ? F
  : F extends (...args: infer A) => infer R
    ? (...args: [...A, requestKey: string]) => R
    : F extends object
      ? { [K in keyof F]: WithKey<F[K]> }
      : F;

const pendingByScope = new Map<string, Pending>();

/** What came back from a save sent with fetch. */
export type Reply = { status: number; error?: unknown };

/**
 * The server did not say what happened: a gateway's page, or a fault it could not name. A named
 * reason is clear whatever its number: after "the email could not be sent" the next press is new.
 */
export const isUnclear = ({ status, error }: Reply): boolean =>
  status === 0 ||
  (status >= 400 &&
    (typeof error !== "string" || ["invalid", "failed", "unavailable"].includes(error)));

/**
 * The one-time key for a save sent with fetch (not a server action): the same scope and values get
 * the same key until `answered(reply)` hears a clear answer, saved or refused for a reason. When the
 * network dropped, or the server could not say what happened, the retry keeps the key.
 */
export function takeKey(
  scope: string,
  values: unknown,
): { key: string; answered: (reply: Reply) => void } {
  const pending = pendingByScope.get(scope) ?? new Map<string, Entry>();
  pendingByScope.set(scope, pending);
  const print = fingerprint([values]);
  // Lost until it is heard of: nothing tells this place that the network dropped.
  const entry = pending.get(print) ?? { key: newRequestKey(), isLost: true };
  pending.set(print, entry);
  return {
    key: entry.key,
    answered: (reply) => {
      if (isUnclear(reply)) return;
      if (reply.status < 400) saved(pending, print);
      else if (pending.get(print) === entry) pending.delete(print);
    },
  };
}
