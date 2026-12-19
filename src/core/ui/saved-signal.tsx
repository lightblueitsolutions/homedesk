"use client";

import { useEffect, useRef } from "react";
import { t } from "@/core/i18n";
import { flashSavedTick } from "./saved-tick";
import "./saved-tick.css";

/**
 * For a save that has no save button to change (a switch that saves when flipped, a dialog that
 * closes after saving): put this where the old "Saved." note was. When `show` turns true it shows
 * the green tick at the top right of the card around it (or of the screen) and tells screen readers
 * "Saved." (also when it is already true as the card appears, such as after a reload that carried
 * the saved news in the address). It shows no words on screen (Ibrahim, 20 Dec 2026: no separate "Saved" note).
 *
 * With a save button, use ActionButton's `done` instead (the button itself reads "Saved").
 */
/**
 * True when a screen's ok message is just the plain "Saved." of that screen (any language file
 * key ending in "saved" reads "Saved." or "<Thing> saved."), so it becomes the green tick.
 */
export function isSavedNote(msg: { ok: boolean; text: string } | null | undefined): boolean {
  return Boolean(msg?.ok && /^(\p{L}+ )?saved\.?$/iu.test(msg.text.trim()));
}

export function SavedSignal({
  show,
  message,
  quiet,
}: {
  show: boolean;
  message?: string;
  /** The words are already in a status line of the screen: show the tick only. */
  quiet?: boolean;
}) {
  const here = useRef<HTMLSpanElement>(null);
  const was = useRef(false);
  useEffect(() => {
    if (show && !was.current) flashSavedTick(here.current);
    was.current = show;
  }, [show]);
  // The words exist only while saved, so a screen never has an empty extra status line.
  return (
    <span ref={here} className="hd-saved-signal">
      {show && !quiet ? (
        <span className="hd-sr-only" role="status">
          {message ?? t("core.feel.savedNote")}
        </span>
      ) : null}
    </span>
  );
}
