import * as React from "react";

/**
 * The company's own words (standard v4.1 §3.2): what it calls a branch, one and many, and the
 * person who heads one. Every language text writes them as placeholders, never as a fixed word:
 *
 *   {Loc} {loc}          one branch, capitalised / lower case   ("Store", "store")
 *   {Locs} {locs}        many                                   ("Stores", "stores")
 *   {LocHead} {locHead}  the branch head                        ("Store Manager", "store manager")
 *   {ALoc} {aLoc}        one branch with "a" or "an"            ("An outlet", "a store")
 *
 * t() fills them by itself from the signed-in person's company, wherever it runs:
 *   - server components: from getAccess() (my_access carries the words), kept for the request
 *     with React cache();
 *   - client components while the server renders them: from CompanyWordsProvider's context;
 *   - in the browser: the words CompanyWordsProvider was given (one company per tab).
 *   - a route handler or server action: inside withWords(me.words, () => ...), or by passing
 *     t(key, wordVars(words)). React cache() keeps nothing there.
 * Code with no company behind it (sign-in, platform console, public pages) gets the neutral words.
 */
export interface CompanyWords {
  branch: string;
  branches: string;
  head: string;
}

/** The standard's default words, used when no company is known. */
export const NEUTRAL_WORDS: CompanyWords = {
  branch: "Location",
  branches: "Locations",
  head: "Location head",
};

const lowerFirst = (s: string) => (/^[A-Z][a-z]/.test(s) ? s[0]!.toLowerCase() + s.slice(1) : s);
const upperFirst = (s: string) => (s ? s[0]!.toUpperCase() + s.slice(1) : s);

/** "a" or "an" before a word, by its sound in the common cases ("an office", "a unit", "an HQ"). */
export function articleFor(word: string): "a" | "an" {
  const w = word.trim();
  if (/^(uni|use|usu|eu|one|once)/i.test(w)) return "a";
  if (/^(hour|honou?r|heir)/i.test(w)) return "an";
  // Initials such as "HQ" or "MLP" are read letter by letter.
  if (/^[A-Z]{2,4}\b/.test(w)) return /^[AEFHILMNORSX]/.test(w) ? "an" : "a";
  return /^[aeiou]/i.test(w) ? "an" : "a";
}

/** The placeholder values for a company's words. Lower-case forms keep acronyms ("HQ") as they are. */
export function wordVars(w: CompanyWords): Record<string, string> {
  const lowerAll = (s: string) => s.split(" ").map(lowerFirst).join(" ");
  const loc = lowerAll(w.branch);
  const a = articleFor(w.branch);
  return {
    Loc: upperFirst(w.branch),
    loc,
    aLoc: `${a} ${loc}`,
    ALoc: `${upperFirst(a)} ${loc}`,
    Locs: upperFirst(w.branches),
    locs: lowerAll(w.branches),
    LocHead: upperFirst(w.head),
    locHead: lowerAll(w.head),
  };
}

/** Reads untrusted words (a database answer) into CompanyWords, or null when any is missing. */
export function parseWords(raw: unknown): CompanyWords | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Record<string, unknown>;
  const ok = (v: unknown) => typeof v === "string" && v.trim().length >= 2;
  return ok(r.branch) && ok(r.branches) && ok(r.head)
    ? { branch: String(r.branch), branches: String(r.branches), head: String(r.head) }
    : null;
}

// React's server-component build has no createContext: there the request store below is used.
const createContext = (React as unknown as Record<string, unknown>)["createContext"] as
  (<T>(value: T) => React.Context<T>) | undefined;

/** Given by CompanyWordsProvider to the client components under it (null in server components). */
export const WordsContext =
  typeof createContext === "function" ? createContext<CompanyWords | null>(null) : null;

// One per server request in server components (React cache); a fresh object elsewhere.
const requestStore = React.cache(() => ({ words: null as CompanyWords | null }));
let browserWords: CompanyWords | null = null;
// Set only while a synchronous withWords() call runs (no await can slip in between).
let scopedWords: CompanyWords | null = null;

/**
 * Route handlers and server actions: runs fn with the company's words. fn must be synchronous
 * (a promise it returns is refused), so another request can never see these words.
 */
export function withWords<T>(words: CompanyWords, fn: () => T): T {
  const before = scopedWords;
  scopedWords = words;
  try {
    const out = fn();
    if (out && typeof (out as { then?: unknown }).then === "function") {
      throw new Error("withWords takes a synchronous function only");
    }
    return out;
  } finally {
    scopedWords = before;
  }
}

/** Server components: called by getAccess() once the signed-in person's company is known. */
export function setRequestWords(words: CompanyWords | null): void {
  if (words) requestStore().words = words;
}

/** Browser only: called by CompanyWordsProvider before its children render. */
export function setBrowserWords(words: CompanyWords): void {
  if (typeof window !== "undefined") browserWords = words;
}

/** The words of the company being shown right now (see the top of this file). */
export function currentWords(): CompanyWords {
  if (scopedWords) return scopedWords;
  if (typeof window !== "undefined") return browserWords ?? NEUTRAL_WORDS;
  if (WordsContext) {
    // A client component rendered on the server: read the provider's context. Outside a render
    // (an event handler cannot run on the server) React throws, and the neutral words are used.
    // use() is the one React API that may be called conditionally (React docs); t() is not a hook,
    // so the hooks lint rule cannot see that this only runs during a server render.
    try {
      // eslint-disable-next-line react-hooks/rules-of-hooks
      return React.use(WordsContext) ?? NEUTRAL_WORDS;
    } catch {
      return NEUTRAL_WORDS;
    }
  }
  return requestStore().words ?? NEUTRAL_WORDS;
}
