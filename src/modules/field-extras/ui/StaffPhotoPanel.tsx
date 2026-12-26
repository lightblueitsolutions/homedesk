"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useRef, useState } from "react";
import { ActionButton, Button, ReservedImage, SavedSignal } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  STAFF_PHOTO_MAX_BYTES,
  STAFF_PHOTO_SIDE,
  type FieldExtrasErrorKey,
  type FieldExtrasResult,
} from "../model";
import "./field-extras.css";

/** Cuts a picked photo to a centred square and makes it small enough (JPEG, under 100 KB). */
export async function squarePicture(
  file: File,
): Promise<{ data: string; mimeType: "image/jpeg" } | null> {
  let bitmap: ImageBitmap;
  try {
    bitmap = await createImageBitmap(file);
  } catch {
    return null;
  }
  const side = Math.min(bitmap.width, bitmap.height);
  const out = Math.min(STAFF_PHOTO_SIDE, side);
  const canvas = document.createElement("canvas");
  canvas.width = out;
  canvas.height = out;
  const ctx = canvas.getContext("2d");
  if (!ctx) return null;
  ctx.drawImage(
    bitmap,
    (bitmap.width - side) / 2,
    (bitmap.height - side) / 2,
    side,
    side,
    0,
    0,
    out,
    out,
  );
  bitmap.close();
  for (const quality of [0.85, 0.7, 0.55, 0.4]) {
    const blob = await new Promise<Blob | null>((res) => canvas.toBlob(res, "image/jpeg", quality));
    if (blob && blob.size <= STAFF_PHOTO_MAX_BYTES) {
      const bytes = new Uint8Array(await blob.arrayBuffer());
      let bin = "";
      for (let i = 0; i < bytes.length; i += 0x8000)
        bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
      return { data: btoa(bin), mimeType: "image/jpeg" };
    }
  }
  return null;
}

/**
 * A staff picture (the technician card, Phase 3 section 12): customers see it with the name and
 * role on the tracking page, when the company shows driver details. The phone cuts it to a small
 * square before sending; the database checks the type and the size again.
 */
export function StaffPhotoPanel({
  staffId,
  name,
  hasPhoto,
  forSelf,
  save,
  remove,
}: {
  /** Whose picture; omit for the signed-in person's own. */
  staffId?: string;
  name: string;
  hasPhoto: boolean;
  forSelf: boolean;
  save: WithKey<
    (input: {
      staffId?: string;
      mimeType: string;
      data: string;
    }) => Promise<FieldExtrasResult<{ staff_id: string }>>
  >;
  remove: WithKey<
    (input: { staffId?: string }) => Promise<FieldExtrasResult<{ staff_id: string }>>
  >;
}) {
  const router = useRouter();
  const input = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<FieldExtrasErrorKey[]>([]);
  const [note, setNote] = useState<string | null>(null);
  const [problem, setProblem] = useState<string | null>(null);
  const [version, setVersion] = useState(0);
  const [has, setHas] = useState(hasPhoto);
  const src = `/api/staff-photo/${staffId ?? "me"}?v=${version}`;

  const pick = async (file: File | undefined) => {
    if (input.current) input.current.value = "";
    if (!file) return;
    setErrors([]);
    setNote(null);
    setProblem(null);
    if (!file.type.startsWith("image/")) return setProblem(t("fieldExtras.photo.notPicture"));
    setBusy(true);
    const pic = await squarePicture(file);
    if (!pic) {
      setBusy(false);
      return setProblem(t("fieldExtras.photo.tooBig"));
    }
    const r = await keyed(
      save,
      "StaffPhotoPanel.save",
    )({ staffId, ...pic }).catch(() => ({
      ok: false as const,
      errors: ["failed" as const],
    }));
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setHas(true);
    setVersion((v) => v + 1);
    setNote(t("fieldExtras.photo.saved"));
    router.refresh();
  };

  const drop = async () => {
    setBusy(true);
    setErrors([]);
    setNote(null);
    const r = await keyed(
      remove,
      "StaffPhotoPanel.remove",
    )({ staffId }).catch(() => ({
      ok: false as const,
      errors: ["failed" as const],
    }));
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setHas(false);
    setNote(t("fieldExtras.photo.removed"));
    router.refresh();
  };

  return (
    <section className="fx-panel" aria-labelledby="fx-photo-title" data-testid="staff-photo">
      <h2 id="fx-photo-title" className="fx-title">
        {forSelf ? t("fieldExtras.photo.title") : t("fieldExtras.photo.forStaff", { name })}
      </h2>
      <p className="fx-muted">{t("fieldExtras.photo.hint")}</p>
      <div className="fx-tech">
        {has ? (
          <ReservedImage
            className="fx-avatar"
            src={src}
            alt={t("fieldExtras.photo.alt", { name })}
            width={80}
            height={80}
            round
          />
        ) : (
          <p className="fx-muted">{t("fieldExtras.photo.none")}</p>
        )}
        <div className="fx-row">
          <Button variant="secondary" disabled={busy} onClick={() => input.current?.click()}>
            {busy
              ? t("fieldExtras.photo.working")
              : forSelf
                ? t("fieldExtras.photo.take")
                : t("fieldExtras.photo.choose")}
          </Button>
          {has ? (
            <ActionButton
              actsAtOnce
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              variant="ghost"
              disabled={busy}
              onAction={() => drop()}
            >
              {t("fieldExtras.photo.remove")}
            </ActionButton>
          ) : null}
        </div>
      </div>
      <input
        ref={input}
        type="file"
        accept="image/*"
        capture={forSelf ? "user" : undefined}
        hidden
        aria-label={t("fieldExtras.photo.choose")}
        onChange={(e) => void pick(e.target.files?.[0])}
      />
      {problem ? (
        <p className="fx-needed" role="alert">
          {problem}
        </p>
      ) : null}
      {errors.length ? (
        <div className="fx-errors" role="alert">
          {errors.map((e) => (
            <p key={e}>{t(`fieldExtras.errors.${e}`)}</p>
          ))}
        </div>
      ) : null}
      {/* A saved picture shows the green tick; other news (removed) stays in words. */}
      <SavedSignal show={note === t("fieldExtras.photo.saved")} />
      {note && note !== t("fieldExtras.photo.saved") ? (
        <p className="fx-ok" role="status">
          {note}
        </p>
      ) : null}
    </section>
  );
}
