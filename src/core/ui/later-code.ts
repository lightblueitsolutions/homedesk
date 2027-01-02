/** When the page stands and the line is free again. */
const AFTER_MS = 1_200;
/** The longest wait between two tries of a part that the page needs. */
const LONGEST_WAIT_MS = 30_000;
/** Ahead of its time a part is tried so many times, over about a minute; then only when it is wanted. */
const TRIES_AHEAD = 6;

/** Code that is not part of the page's first download. */
export interface LaterCode<T> {
  /** The code when it is there, else null. */
  now: () => T | null;
  /** Fetches it, once. When it could not come, the next call tries again. */
  get: () => Promise<T>;
  /** Fetches it and never gives up: for a part the page shows already. */
  wait: () => Promise<T>;
}

const known = new Set<() => Promise<unknown>>();
const ahead = new Set<() => Promise<unknown>>();
let timer: ReturnType<typeof setTimeout> | null = null;

function fetchAhead() {
  timer = null;
  for (const get of ahead) keepTrying(get, 1_000, TRIES_AHEAD).catch(() => undefined);
  ahead.clear();
}

function keepTrying<T>(get: () => Promise<T>, ms: number, left: number): Promise<T> {
  return get().catch(async (error: unknown) => {
    if (left <= 1) throw error;
    await new Promise((r) => setTimeout(r, ms));
    return keepTrying(get, Math.min(ms * 2, LONGEST_WAIT_MS), left - 1);
  });
}

/**
 * Names a part of the page whose code comes after the page, so that it does not hold the page up
 * (DL-6240). With `isAhead` it is fetched by itself a moment after the page stands, so that it is
 * there before anyone asks for it; without, only when it is asked for.
 */
export function laterCode<T>(load: () => Promise<T>, isAhead: boolean): LaterCode<T> {
  let value: T | null = null;
  let coming: Promise<T> | null = null;
  let waiting: Promise<T> | null = null;
  const get = () =>
    (coming ??= load().then(
      (code) => (value = code),
      (error: unknown) => {
        coming = null;
        throw error;
      },
    ));
  known.add(get);
  if (isAhead && typeof window !== "undefined") {
    ahead.add(get);
    timer ??= setTimeout(fetchAhead, AFTER_MS);
  }
  return { now: () => value, get, wait: () => (waiting ??= keepTrying(get, 1_000, Infinity)) };
}

/** Fetches every part named so far. The tests of the screens start with everything there. */
export async function fetchKnown(): Promise<void> {
  while (known.size > 0) {
    const all = [...known];
    known.clear();
    await Promise.all(all.map((get) => get()));
  }
}
