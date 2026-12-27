"use client";

import { useRef, useState } from "react";
import { fitPhoto } from "@/core/files/fit-photo";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  COMPLAINT_PHOTO_ACCEPT,
  COMPLAINT_PHOTO_MAX_COUNT,
  COMPLAINT_PHOTO_MAX_MB,
  photoRefusal,
} from "../model";
import { photoRefusalText } from "./photo-refusal";

/** A photo picked for a complaint that is not saved yet. */
export interface WaitingPhoto {
  id: string;
  file: File;
}

/**
 * The photo box of a new complaint (Phase 3 section 10.1, DL-6421). The photos wait on this device
 * and are sent once the complaint is saved, so a form that is left never leaves a file behind.
 */
export function NewComplaintPhotos({
  photos,
  setPhotos,
  disabled,
}: {
  photos: WaitingPhoto[];
  setPhotos: (next: WaitingPhoto[]) => void;
  disabled: boolean;
}) {
  const input = useRef<HTMLInputElement>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const isFull = photos.length >= COMPLAINT_PHOTO_MAX_COUNT;

  const add = async (picked: File[]) => {
    const files = await Promise.all(picked.map(fitPhoto));
    const refused = files.find((f) => photoRefusal(f));
    setProblem(refused ? photoRefusalText(refused) : null);
    const good = files
      .filter((f) => !photoRefusal(f))
      .map((file) => ({ id: crypto.randomUUID(), file }));
    setPhotos([...photos, ...good].slice(0, COMPLAINT_PHOTO_MAX_COUNT));
  };

  return (
    <div className="cmp-detail" role="group" aria-label={t("complaints.photos.title")}>
      <span className="cmp-label">{t("complaints.photos.title")}</span>
      {photos.length ? (
        <ul className="cmp-photos">
          {photos.map((p) => (
            <li key={p.id}>
              <span className="cmp-photos__name">{p.file.name}</span>
              <Button
                size="sm"
                variant="ghost"
                disabled={disabled}
                aria-label={t("complaints.new.removePhoto", { name: p.file.name })}
                onClick={() => {
                  setProblem(null);
                  setPhotos(photos.filter((x) => x.id !== p.id));
                }}
              >
                {t("complaints.photos.remove")}
              </Button>
            </li>
          ))}
        </ul>
      ) : null}
      {isFull ? (
        <p className="cmp-muted">{t("complaints.photos.full", { n: COMPLAINT_PHOTO_MAX_COUNT })}</p>
      ) : (
        <>
          <div>
            <Button variant="secondary" disabled={disabled} onClick={() => input.current?.click()}>
              {t("complaints.photos.add")}
            </Button>
          </div>
          <input
            ref={input}
            type="file"
            accept={COMPLAINT_PHOTO_ACCEPT}
            multiple
            hidden
            aria-label={t("complaints.photos.add")}
            onChange={(e) => {
              const files = [...(e.target.files ?? [])];
              if (input.current) input.current.value = "";
              if (files.length) void add(files);
            }}
          />
          <p className="cmp-muted">
            {t("complaints.photos.hint", {
              n: COMPLAINT_PHOTO_MAX_COUNT,
              mb: COMPLAINT_PHOTO_MAX_MB,
            })}
          </p>
        </>
      )}
      {problem ? (
        <p role="alert" className="cmp-error">
          {problem}
        </p>
      ) : null}
    </div>
  );
}
