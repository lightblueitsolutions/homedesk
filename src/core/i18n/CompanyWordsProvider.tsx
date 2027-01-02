"use client";

import { Fragment, useEffect, useState, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import { ALL_WORDS_EVENT } from "./add-words";
import { setBrowserWords, WordsContext, type CompanyWords } from "./words";

/** How often open screens check whether the Owner changed the words or the display switches. */
export const WORDS_POLL_MS = 30_000;

const same = (a: CompanyWords, b: CompanyWords) =>
  a.branch === b.branch && a.branches === b.branches && a.head === b.head;

// True while the person is in a field: new words draw every text again, which would empty it.
const isTyping = () => {
  const el = document.activeElement;
  return (
    el instanceof HTMLInputElement ||
    el instanceof HTMLTextAreaElement ||
    el instanceof HTMLSelectElement ||
    (el instanceof HTMLElement && el.isContentEditable)
  );
};

/**
 * Gives every client component under it the company's words (standard 3.2), and keeps them live:
 * when the Owner changes them, other open screens refresh within half a minute (DL-2770). The
 * children are keyed by the words, so every text is drawn again with the new word. The company's
 * screen display switches (the clock's date, hidden phone numbers) are kept live the same way; they
 * keep every field as it is, so they never wait for the person to leave one (DL-5249).
 */
export function CompanyWordsProvider({
  words,
  display,
  children,
}: {
  words: CompanyWords;
  /** The display switches as this screen was drawn with them (displayMark). */
  display?: string;
  children: ReactNode;
}) {
  setBrowserWords(words);
  const router = useRouter();
  // Counts up when a text was missing and the whole list has come (add-words.ts).
  const [drawing, setDrawing] = useState(0);

  useEffect(() => {
    const draw = () => {
      if (!isTyping()) setDrawing((n) => n + 1);
    };
    window.addEventListener(ALL_WORDS_EVENT, draw);
    return () => window.removeEventListener(ALL_WORDS_EVENT, draw);
  }, []);

  useEffect(() => {
    let stopped = false;
    async function check() {
      if (document.visibilityState !== "visible") return;
      try {
        const res = await fetch("/api/me/words", { cache: "no-store" });
        if (!res.ok) return;
        const body = (await res.json()) as { words?: CompanyWords; display?: string };
        const newWords = body.words !== undefined && !same(body.words, words);
        const newDisplay =
          display !== undefined && body.display !== undefined && body.display !== display;
        if (newWords && isTyping()) return; // asked again next time
        if (!stopped && (newWords || newDisplay)) router.refresh();
      } catch {
        // Offline or a brief network drop: try again at the next check.
      }
    }
    const timer = window.setInterval(check, WORDS_POLL_MS);
    const onVisible = () => void check();
    document.addEventListener("visibilitychange", onVisible);
    return () => {
      stopped = true;
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisible);
    };
  }, [words, display, router]);

  const Ctx = WordsContext!;
  return (
    <Ctx.Provider value={words}>
      <Fragment key={`${words.branch}|${words.branches}|${words.head}|${drawing}`}>
        {children}
      </Fragment>
    </Ctx.Provider>
  );
}
