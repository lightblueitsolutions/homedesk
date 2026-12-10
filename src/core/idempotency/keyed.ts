import { newRequestKey } from "./key";

/**
 * Gives a save its one-time key, once per user action (standard 1.3, DL-2402).
 *
 * `keyed(save)` returns the same save without its last argument (the key). The key is made when
 * the person starts the action and is kept until the action is answered:
 *  - a second tap with the same values while the first is still on its way sends the SAME key, so
 *    the database saves once and answers both taps with the first answer;
 *  - when the call fails before any answer arrives (the network dropped), the key is kept, so
 *    trying again with the same values cannot save twice either;
 *  - once an answer arrives (saved or refused), the next tap is a new action with a new key.
 * The same values to a different save never share a key.
 */
type Save = (...args: never[]) => Promise<unknown>;
type Pending = Map<string, string>;

const pendingBySave = new WeakMap<Save, Pending>();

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
): (...args: WithoutLast<Parameters<F>>) => ReturnType<F> {
  return ((...args: unknown[]) => {
    let pending = pendingBySave.get(save);
    if (!pending) {
      pending = new Map();
      pendingBySave.set(save, pending);
    }
    const print = fingerprint(args);
    const key = pending.get(print) ?? newRequestKey();
    pending.set(print, key);
    const done = () => {
      if (pending.get(print) === key) pending.delete(print);
    };
    return (save as unknown as (...a: unknown[]) => Promise<unknown>)(...args, key).then(
      (answer) => {
        done();
        return answer;
      },
      (failure: unknown) => {
        // No answer arrived: keep the key so the retry of this action cannot save twice.
        throw failure;
      },
    );
  }) as unknown as (...args: WithoutLast<Parameters<F>>) => ReturnType<F>;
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

const pendingByScope = new Map<string, string>();

/**
 * The one-time key for a save sent with fetch (not a server action): the same scope and values
 * get the same key until `answered()` is called (call it once any reply arrives, saved or
 * refused; leave it when the network dropped so the retry keeps the key).
 */
export function takeKey(scope: string, values: unknown): { key: string; answered: () => void } {
  const print = `${scope}\u0000${fingerprint([values])}`;
  const key = pendingByScope.get(print) ?? newRequestKey();
  pendingByScope.set(print, key);
  return {
    key,
    answered: () => {
      if (pendingByScope.get(print) === key) pendingByScope.delete(print);
    },
  };
}
