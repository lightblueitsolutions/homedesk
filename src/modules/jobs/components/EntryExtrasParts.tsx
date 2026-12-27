"use client";

import { useEffect, useRef, useState } from "react";
import { fitPhoto, isBigPhoto } from "@/core/files/fit-photo";
import { useMakingPhoto } from "@/core/files/use-making-photo";
import { Button, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { FreeSlot } from "@/modules/booking/model";
import { ORDER_PHOTO_MAX, ORDER_PHOTO_MB, ORDER_PHOTO_TYPES } from "../direct-upload";
import {
  fieldProblem,
  photoProblem,
  type EntryExtraActions,
  type EntryField,
} from "../entry-extras";
import "@/modules/booking/components/booking.css";

/** One of the company's own details on a new entry. Nothing here is required to save the entry. */
export function EntryFieldBox({
  field,
  value,
  file,
  photoFits,
  showProblems,
  onChange,
  onFile,
}: {
  field: EntryField;
  value: string | boolean | undefined;
  file: File | undefined;
  /** False once the order's five photos are chosen. */
  photoFits: boolean;
  showProblems: boolean;
  onChange: (value: string | boolean) => void;
  onFile: (file: File | null) => void;
}) {
  const [refused, setRefused] = useState<string | null>(null);
  if (field.type === "toggle")
    return <Toggle label={field.label} checked={value === true} onChange={onChange} />;
  if (field.type === "photo")
    return (
      <div className="jobs-field">
        {file ? (
          <PhotoRow label={field.label} name={file.name} onRemove={() => onFile(null)} />
        ) : photoFits ? (
          <Field
            label={field.label}
            hint={t("jobs.sheet.photoHint", { mb: ORDER_PHOTO_MB })}
            error={refused ?? undefined}
          >
            <input
              type="file"
              accept={ORDER_PHOTO_TYPES.join(",")}
              className="cust-file"
              onChange={async (e) => {
                const picked = e.target.files?.[0];
                e.target.value = "";
                if (!picked) return;
                const next = isBigPhoto(picked) ? await fitPhoto(picked) : picked;
                const why = photoProblem(next);
                setRefused(why ? photoWords(why, next) : null);
                if (!why) onFile(next);
              }}
            />
          </Field>
        ) : (
          <p className="jobs-muted">
            <strong>{field.label}</strong> {t("jobs.entry.photosFull", { max: ORDER_PHOTO_MAX })}
          </p>
        )}
      </div>
    );
  const text = typeof value === "string" ? value : "";
  const error =
    showProblems && fieldProblem(field, value) ? t("jobs.entry.amountInvalid") : undefined;
  return (
    <Field label={field.label} error={error}>
      {field.type === "dropdown" ? (
        <Select
          value={text}
          onChange={(e) => onChange(e.target.value)}
          options={[
            { value: "", label: t("jobs.entry.notChosen") },
            ...(field.options ?? []).map((o) => ({ value: o, label: o })),
          ]}
        />
      ) : field.type === "long_text" ? (
        <textarea
          className="cust-textarea"
          rows={2}
          maxLength={2000}
          value={text}
          onChange={(e) => onChange(e.target.value)}
        />
      ) : (
        <Input
          value={text}
          maxLength={200}
          type={field.type === "date" ? "date" : field.type === "text" ? "text" : "number"}
          step={field.type === "money" ? "0.01" : field.type === "number" ? "any" : undefined}
          inputMode={field.type === "number" || field.type === "money" ? "decimal" : undefined}
          onChange={(e) => onChange(e.target.value)}
        />
      )}
    </Field>
  );
}

const photoWords = (why: "tooBig" | "notPhoto", file: File) =>
  t(`jobs.entry.${why === "tooBig" ? "photoTooBig" : "photoNotPhoto"}`, {
    name: file.name,
    mb: ORDER_PHOTO_MB,
  });

function PhotoRow({
  label,
  name,
  onRemove,
}: {
  label?: string;
  name: string;
  onRemove: () => void;
}) {
  return (
    <div className="jobs-entry__photo">
      <span className="jobs-break">
        {label ? <strong className="jobs-entry__photo-label">{label}</strong> : null}
        <span>{name}</span>
      </span>
      <Button
        type="button"
        size="sm"
        variant="ghost"
        onClick={onRemove}
        aria-label={t("jobs.entry.photoRemoveName", { name })}
      >
        {t("jobs.entry.photoRemove")}
      </Button>
    </div>
  );
}

/** Up to five photos, sent once the order exists. */
export function EntryPhotos({
  photos,
  room,
  orders,
  onChange,
}: {
  photos: File[];
  /** How many more fit. */
  room: number;
  /** With more than one order the photos go on each. */
  orders: number;
  onChange: (photos: File[]) => void;
}) {
  const [refused, setRefused] = useState<string | null>(null);
  const isMaking = useMakingPhoto();
  // What is in the list now: it may have changed while a photo was being made smaller.
  const now = useRef({ photos, room });
  useEffect(() => {
    now.current = { photos, room };
  });
  const add = async (picked: File[]) => {
    const files = picked.some(isBigPhoto) ? await Promise.all(picked.map(fitPhoto)) : picked;
    const { photos, room } = now.current;
    const wrong = files.map((f) => [photoProblem(f), f] as const).find(([why]) => why);
    const good = files.filter((f) => !photoProblem(f));
    setRefused(
      wrong?.[0]
        ? photoWords(wrong[0], wrong[1])
        : good.length > room
          ? t("jobs.entry.photosFull", { max: ORDER_PHOTO_MAX })
          : null,
    );
    if (good.length && room > 0) onChange([...photos, ...good.slice(0, room)]);
  };
  return (
    <div className="jobs-field">
      <Field
        label={t("jobs.entry.photos")}
        hint={
          t("jobs.entry.photosHint", { max: ORDER_PHOTO_MAX, mb: ORDER_PHOTO_MB }) +
          (orders > 1 ? ` ${t("jobs.entry.photosEach")}` : "")
        }
        error={
          room < 0 ? t("jobs.entry.photosFull", { max: ORDER_PHOTO_MAX }) : (refused ?? undefined)
        }
      >
        <input
          type="file"
          multiple
          accept={ORDER_PHOTO_TYPES.join(",")}
          className="cust-file"
          disabled={room <= 0 || isMaking}
          onChange={(e) => {
            const files = [...(e.target.files ?? [])];
            e.target.value = "";
            void add(files);
          }}
        />
      </Field>
      {isMaking ? (
        <p className="jobs-muted" role="status">
          {t("core.feel.photo")}
        </p>
      ) : null}
      {photos.map((f, i) => (
        <PhotoRow
          key={`${i}-${f.name}`}
          name={f.name}
          onRemove={() => {
            setRefused(null);
            onChange(photos.filter((_, n) => n !== i));
          }}
        />
      ))}
    </div>
  );
}

/** The free time slots of one workspace on the requested day. Optional: it can be given later. */
export function EntrySlot({
  title,
  branchId,
  workspaceId,
  day,
  value,
  load,
  onPick,
}: {
  title: string;
  branchId: string;
  workspaceId: string;
  day: string;
  value: string | undefined;
  load: EntryExtraActions["loadSlots"];
  onPick: (startsAt: string | null) => void;
}) {
  const query = `${branchId}|${workspaceId}|${day}`;
  const [answer, setAnswer] = useState<{
    q: string;
    free: Array<FreeSlot & { free: number }> | null;
  } | null>(null);
  useEffect(() => {
    if (!day) return;
    let live = true;
    void load(branchId, workspaceId, day)
      .catch(() => null)
      .then((free) => live && setAnswer({ q: `${branchId}|${workspaceId}|${day}`, free }));
    return () => {
      live = false;
    };
  }, [load, branchId, workspaceId, day]);
  const now = answer?.q === query ? answer : null;
  return (
    <div className="jobs-field" role="group" aria-label={title}>
      <strong>{title}</strong>
      <p className="jobs-muted">{t("jobs.entry.slotHint")}</p>
      {!day ? null : !now ? (
        <p className="jobs-muted">{t("booking.public.form.slotsLoading")}</p>
      ) : now.free === null ? (
        <p className="jobs-field-error" role="alert">
          {t("jobs.entry.slotsFailed")}
        </p>
      ) : now.free.length === 0 ? (
        <p className="jobs-muted">{t("booking.public.form.noSlots")}</p>
      ) : (
        <div className="bk-choices bk-choices--slots">
          {now.free.map((s) => (
            <button
              key={s.starts_at}
              type="button"
              className="bk-choice"
              aria-pressed={value === s.starts_at}
              onClick={() => onPick(value === s.starts_at ? null : s.starts_at)}
            >
              {s.label}
              <br />
              <small>{t("booking.job.free", { n: s.free })}</small>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}
