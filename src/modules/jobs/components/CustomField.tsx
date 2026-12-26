"use client";

import { useEffect, useState } from "react";
import { t } from "@/core/i18n";
import { Button, Field, Input, Select, Toggle } from "@/core/ui";
import { ORDER_PHOTO_MAX, ORDER_PHOTO_MB, ORDER_PHOTO_TYPES } from "../direct-upload";
import { fieldBoxId, type SheetField } from "../model";

/** Brings a detail's box into view and puts the cursor in it. */
export function openFieldBox(fieldId: string) {
  const box = document.getElementById(fieldBoxId(fieldId));
  box?.scrollIntoView?.({ block: "center" });
  box?.focus({ preventScroll: true });
}

/** "Needed first: Weight, Delivery slot." */
export const fillFirst = (missing: SheetField[]) =>
  t("jobs.sheet.fillFirst", { names: missing.map((f) => f.label).join(", ") });

/**
 * After a step is refused for an empty detail: which boxes to mark, and the first one opened.
 * The box opens once the screen has drawn again, because it is locked while the step is sent.
 */
export function useNeededFields() {
  const [needed, setNeeded] = useState<string[]>([]);
  useEffect(() => {
    if (needed[0]) openFieldBox(needed[0]);
  }, [needed]);
  return { needed, need: (missing: SheetField[]) => setNeeded(missing.map((f) => f.id)) };
}

/** What is saved for a typed value: nothing for an empty box, a number for number and money. */
function asStored(field: SheetField, value: string): string | number | null {
  if (value === "") return null;
  return field.type === "number" || field.type === "money" ? Number(value) : value;
}

/** One of the company's own details on an order: its box, saved on its own. */
export function CustomField({
  field,
  stageName,
  disabled,
  attention = false,
  onSave,
  onPhoto,
  photos = [],
  photosFull = false,
  onView,
}: {
  field: SheetField;
  stageName: string;
  disabled: boolean;
  /** This is the detail that stopped the last step: the box says so. */
  attention?: boolean;
  onSave: (value: string | number | boolean | null, reason: string | null) => Promise<boolean>;
  /** Sends a chosen photo and saves it as this detail. */
  onPhoto: (file: File) => Promise<boolean>;
  /** The photos already on the order, numbered as the screen shows them: one can be this detail. */
  photos?: { id: string; n: number; name?: string | null }[];
  /** The order holds all the photos it can: no file box, only the list. */
  photosFull?: boolean;
  /** Opens the saved photo; left out where the order's photos are listed on the same screen. */
  onView?: () => void;
}) {
  const initial = field.value === null || field.value === undefined ? "" : String(field.value);
  const [value, setValue] = useState(initial);
  const [reason, setReason] = useState("");
  // The order can be read again while the box is open (the office filled it, or this save landed).
  // An untouched box follows the saved value; what the person is typing is never replaced.
  const [saved, setSaved] = useState(initial);
  if (saved !== initial) {
    setSaved(initial);
    if (value === saved || String(asStored(field, value) ?? "") === initial) {
      setValue(initial);
      setReason("");
    }
  }
  const clearing = initial !== "" && value === "";
  const hint = field.required_before_stage_id
    ? t("jobs.sheet.requiredBefore", { stage: stageName })
    : undefined;

  const id = fieldBoxId(field.id);
  const empty = field.value === null || field.value === undefined;
  const error = attention && empty ? t("jobs.sheet.fillThis") : undefined;

  if (field.type === "photo") {
    // An order holds a set number of photos and none is taken off again: once it is full, the
    // detail is filled from them, so a needed photo can never leave an order stuck.
    const allowed = t("jobs.sheet.photoHint", { mb: ORDER_PHOTO_MB });
    const list = (boxId: string) => (
      <Select
        id={boxId}
        value={photos.some((p) => p.id === value) ? value : ""}
        disabled={disabled}
        onChange={(e) => setValue(e.target.value || initial)}
        options={[
          { value: "", label: t("jobs.sheet.photoChoose") },
          ...photos.map((p) => ({
            value: p.id,
            label: p.name
              ? t("jobs.sheet.photoNamed", { n: p.n, name: p.name })
              : t("jobs.sheet.photoNumber", { n: p.n }),
          })),
        ]}
      />
    );
    const rule = photosFull ? t("jobs.sheet.photosFull", { n: ORDER_PHOTO_MAX }) : allowed;
    if (photosFull && !photos.length && empty) {
      return (
        <div className="jobs-field" id={id} tabIndex={-1} role="group" aria-label={field.label}>
          <strong>{field.label}</strong>
          {hint ? <p className="jobs-muted">{hint}</p> : null}
          <p className="jobs-muted">{t("jobs.sheet.photosUnusable", { n: ORDER_PHOTO_MAX })}</p>
        </div>
      );
    }
    return (
      <div className="jobs-field">
        <Field label={field.label} hint={hint ? `${hint} · ${rule}` : rule} error={error} id={id}>
          {photosFull ? (
            list(id)
          ) : (
            <input
              id={id}
              type="file"
              accept={ORDER_PHOTO_TYPES.join(",")}
              className="cust-file"
              disabled={disabled}
              onChange={(e) => {
                const input = e.target;
                const file = input.files?.[0];
                // A choice in the list that was not saved gives way to the new photo.
                setValue(initial);
                // Emptied after each try, so the same photo can be chosen again after a refusal.
                if (file) void onPhoto(file).finally(() => (input.value = ""));
              }}
            />
          )}
        </Field>
        {!photosFull && photos.length ? (
          <Field label={t("jobs.sheet.photoExisting", { label: field.label })} id={`${id}-list`}>
            {list(`${id}-list`)}
          </Field>
        ) : null}
        {value !== initial ? (
          <Button
            size="sm"
            variant="secondary"
            disabled={disabled}
            onClick={() => void onSave(value, null)}
          >
            {t("jobs.common.save")}
          </Button>
        ) : null}
        <p className="jobs-field__photo">
          <span>{t(empty ? "jobs.sheet.photoMissing" : "jobs.sheet.photoAdded")}</span>
          {!empty && onView ? (
            <Button size="sm" variant="ghost" onClick={onView}>
              {t("jobs.sheet.view")}
            </Button>
          ) : null}
        </p>
      </div>
    );
  }
  if (field.type === "toggle") {
    return (
      <Toggle
        id={id}
        checked={field.value === true}
        disabled={disabled}
        label={field.label}
        hint={error ?? hint}
        onChange={(v) => void onSave(v, null)}
      />
    );
  }
  return (
    <div className="jobs-field">
      <Field label={field.label} hint={hint} error={error} id={id}>
        {field.type === "dropdown" ? (
          <Select
            id={id}
            value={value}
            disabled={disabled}
            onChange={(e) => setValue(e.target.value)}
            options={[
              { value: "", label: t("jobs.sheet.choose") },
              ...(field.options ?? []).map((o) => ({ value: o, label: o })),
            ]}
          />
        ) : (
          <Input
            id={id}
            value={value}
            disabled={disabled}
            type={
              field.type === "date"
                ? "date"
                : field.type === "number" || field.type === "money"
                  ? "number"
                  : "text"
            }
            inputMode={field.type === "number" || field.type === "money" ? "decimal" : undefined}
            onChange={(e) => setValue(e.target.value)}
          />
        )}
      </Field>
      {clearing ? (
        <Field label={t("jobs.sheet.clearReason")}>
          <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
        </Field>
      ) : null}
      {value !== initial ? (
        <Button
          size="sm"
          variant="secondary"
          disabled={disabled || (clearing && !reason.trim())}
          onClick={() => void onSave(asStored(field, value), clearing ? reason.trim() : null)}
        >
          {t("jobs.common.save")}
        </Button>
      ) : null}
    </div>
  );
}
