import { en } from "@/locales/en/index.generated";

type Words = { [key: string]: string | Words };

function merge(into: Words, words: Words): void {
  for (const [key, value] of Object.entries(words)) {
    const have = into[key];
    if (typeof value === "string" || typeof have !== "object") into[key] = value;
    else merge(have, value);
  }
}

/** Browser only: adds a file's own words to the page's list. page-words.cjs writes the call. */
export function addWords(words: Words): void {
  merge(en as unknown as Words, words);
}

/** The page has every text now, so what was drawn with a key can be drawn again. */
export const ALL_WORDS_EVENT = "homedesk:all-words";
let asked = false;
let missing: (() => boolean)[] = [];

/**
 * Browser only: a text is missing. Gets the whole list, once (DL-5750). `isHere` says whether the
 * text has come with it. Drawing the page again empties what the person chose on it, so that happens
 * only when it brings a text: one that is in no list stays as it is (DL-5754).
 */
export function askForAllWords(isHere: () => boolean): void {
  missing.push(isHere);
  if (asked) return;
  asked = true;
  void import("./all-words").then(
    ({ all }) => {
      addWords(all);
      if (missing.some((here) => here())) window.dispatchEvent(new Event(ALL_WORDS_EVENT));
      missing = [];
    },
    () => {
      asked = false; // No connection: the next missing text asks again.
    },
  );
}
