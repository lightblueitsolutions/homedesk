"use client";

import { Fragment, useEffect, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import { setBrowserWords, WordsContext, type CompanyWords } from "./words";

/** How often open screens check whether the Owner changed the company's words. */
export const WORDS_POLL_MS = 30_000;

const same = (a: CompanyWords, b: CompanyWords) =>
  a.branch === b.branch && a.branches === b.branches && a.head === b.head;

// True while the person is typing, so a refresh never interrupts them; checked again next time.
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
 * when the Owner changes them, other open screens refresh within half a minute (DL-2772). The
 * children are keyed by the words, so every text is drawn again with the new word.
 */
export function CompanyWordsProvider({
  words,
  children,
}: {
  words: CompanyWords;
  children: ReactNode;
}) {
  setBrowserWords(words);
  const router = useRouter();

  useEffect(() => {
    let stopped = false;
    async function check() {
      if (document.visibilityState !== "visible" || isTyping()) return;
      try {
        const res = await fetch("/api/me/words", { cache: "no-store" });
        if (!res.ok) return;
        const body = (await res.json()) as { words?: CompanyWords };
        if (!stopped && body.words && !same(body.words, words)) router.refresh();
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
  }, [words, router]);

  const Ctx = WordsContext!;
  return (
    <Ctx.Provider value={words}>
      <Fragment key={`${words.branch}|${words.branches}|${words.head}`}>{children}</Fragment>
    </Ctx.Provider>
  );
}
