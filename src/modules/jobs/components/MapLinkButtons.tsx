"use client";

import { useState } from "react";
import { ClipboardPaste, MapPin } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";

/** Google Maps, opened in a new tab so the person can find the place and copy its share link. */
export const GOOGLE_MAPS_URL = "https://www.google.com/maps";

/**
 * Two quick buttons under the Google Maps link box (Ibrahim, 23 Nov: "the Google share link
 * button should be there"): paste the share link the customer sent, straight from the clipboard,
 * and open Google Maps to find the place and copy its share link. Pasting by hand still works;
 * when the browser does not allow reading the clipboard the button says how.
 */
export function MapLinkButtons({ onPaste }: { onPaste: (link: string) => void }) {
  const [note, setNote] = useState<string | null>(null);
  const paste = async () => {
    setNote(null);
    try {
      const text = (await navigator.clipboard.readText()).trim();
      if (!text) {
        setNote(t("jobs.entry.pasteEmpty"));
        return;
      }
      onPaste(text.slice(0, 2000));
    } catch {
      setNote(t("jobs.entry.pasteBlocked"));
    }
  };
  return (
    <div className="jobs-maplink">
      <div className="jobs-maplink__buttons">
        <Button
          variant="secondary"
          icon={<ClipboardPaste size={16} aria-hidden="true" />}
          onClick={() => void paste()}
        >
          {t("jobs.entry.pasteLink")}
        </Button>
        <a
          className="hd-btn hd-btn--secondary hd-focusable jobs-maplink__open"
          href={GOOGLE_MAPS_URL}
          target="_blank"
          rel="noopener noreferrer"
        >
          <MapPin size={16} aria-hidden="true" />
          {t("jobs.entry.openGoogleMaps")}
        </a>
      </div>
      {note ? (
        <p className="jobs-muted" role="status">
          {note}
        </p>
      ) : null}
    </div>
  );
}
