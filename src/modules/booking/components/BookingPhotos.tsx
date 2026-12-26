"use client";

import { useEffect, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { MAX_PHOTOS } from "../model";
import { shrinkPhoto } from "./shrink-photo";

/** A photo the customer picked, ready to send, with its preview on this phone. */
export interface PickedPhoto {
  id: string;
  blob: Blob;
  preview: string;
}

/** Sends photos to the request, one after the other; returns those that did not go through. */
export async function sendPhotos(
  code: string,
  requestKey: string,
  photos: PickedPhoto[],
  onEach: (n: number) => void = () => {},
): Promise<PickedPhoto[]> {
  const left: PickedPhoto[] = [];
  for (const [i, p] of photos.entries()) {
    onEach(i + 1);
    const state = await fetch(`/api/b/${code}/photo?request=${requestKey}`, {
      method: "POST",
      headers: { "Content-Type": "image/jpeg" },
      body: p.blob,
      cache: "no-store",
      credentials: "same-origin",
    })
      .then(async (r) => ((await r.json()) as { state?: string }).state)
      .catch(() => "failed");
    if (state !== "ok") left.push(p);
  }
  return left;
}

/**
 * Up to 3 photos for the request (Phase 3 section 9.1, DL-6420). They stay on the phone until the
 * request is sent. Says who will see them before the first is picked.
 */
export function BookingPhotos({
  photos,
  setPhotos,
  tradeName,
  disabled,
}: {
  photos: PickedPhoto[];
  setPhotos: (next: (cur: PickedPhoto[]) => PickedPhoto[]) => void;
  tradeName: string;
  disabled: boolean;
}) {
  const [note, setNote] = useState<string | null>(null);
  const [reading, setReading] = useState(false);
  const made = useRef<string[]>([]);
  useEffect(() => {
    const all = made.current;
    return () => all.forEach((u) => URL.revokeObjectURL(u));
  }, []);

  const add = async (files: File[]) => {
    setNote(null);
    setReading(true);
    let bad = false;
    for (const f of files.slice(0, MAX_PHOTOS - photos.length)) {
      const blob = await shrinkPhoto(f);
      if (!blob) {
        bad = true;
        continue;
      }
      const preview = URL.createObjectURL(blob);
      made.current.push(preview);
      setPhotos((cur) => [...cur, { id: crypto.randomUUID(), blob, preview }].slice(0, MAX_PHOTOS));
    }
    setReading(false);
    if (bad) setNote(t("booking.public.photos.unreadable"));
    else if (files.length > MAX_PHOTOS - photos.length)
      setNote(t("booking.public.photos.most", { n: MAX_PHOTOS }));
  };

  return (
    <div className="bk-group">
      {photos.length < MAX_PHOTOS ? (
        <>
          <label className="bk-label" htmlFor="bk-photos">
            {t("booking.public.photos.label")}
          </label>
          <input
            id="bk-photos"
            className="bk-input bk-file"
            type="file"
            accept="image/*"
            multiple
            disabled={disabled || reading}
            aria-describedby="bk-photos-who"
            onChange={(e) => {
              const files = [...(e.target.files ?? [])];
              e.target.value = "";
              if (files.length) void add(files);
            }}
          />
        </>
      ) : (
        <p className="bk-label">{t("booking.public.photos.label")}</p>
      )}
      <p className="bk-muted" id="bk-photos-who">
        {t("booking.public.photos.who", { name: tradeName })}
      </p>
      {photos.length ? (
        <ul className="bk-photos">
          {photos.map((p, i) => (
            <li key={p.id}>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={p.preview} alt={t("booking.public.photos.alt", { n: i + 1 })} />
              <button
                type="button"
                className="bk-chip"
                disabled={disabled}
                aria-label={t("booking.public.photos.remove", { n: i + 1 })}
                onClick={() => {
                  setNote(null);
                  setPhotos((cur) => cur.filter((x) => x.id !== p.id));
                }}
              >
                {t("booking.public.photos.removeShort")}
              </button>
            </li>
          ))}
        </ul>
      ) : null}
      <p className="bk-note" role="status" aria-live="polite">
        {reading ? t("booking.public.photos.reading") : note}
      </p>
    </div>
  );
}

/** After the request: how many photos went along, and another try for those that did not. */
export function PhotosSent({
  code,
  requestKey,
  sent,
  left,
}: {
  code: string;
  requestKey: string;
  sent: number;
  left: PickedPhoto[];
}) {
  const [state, setState] = useState({ sent, left });
  const [busy, setBusy] = useState(false);
  const again = async () => {
    setBusy(true);
    const still = await sendPhotos(code, requestKey, state.left);
    setState({ sent: state.sent + state.left.length - still.length, left: still });
    setBusy(false);
  };
  return (
    <>
      {state.sent ? <p>{t("booking.public.photos.added", { n: state.sent })}</p> : null}
      {state.left.length ? (
        <>
          <p>{t("booking.public.photos.notSent", { n: state.left.length })}</p>
          <button
            type="button"
            className="bk-secondary"
            disabled={busy}
            aria-busy={busy}
            onClick={() => void again()}
          >
            {busy
              ? t("core.feel.working")
              : t("booking.public.photos.again", { n: state.left.length })}
          </button>
        </>
      ) : null}
    </>
  );
}
