"use client";
import { fitPhoto, isBigPhoto } from "@/core/files/fit-photo";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRef, useState } from "react";
import {
  ActionButton,
  Badge,
  Button,
  Dialog,
  Icon,
  Input,
  ReservedImage,
  useRefreshAndWait,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { uploadDirect, type FileMeta, type TicketResult } from "@/modules/jobs/direct-upload";
import {
  CHECKLIST_EXTENSIONS,
  CHECKLIST_MAX_BYTES,
  CHECKLIST_PHOTOS_PER_ITEM,
  type FieldExtrasErrorKey,
  type FieldExtrasResult,
  type JobChecklist,
} from "../model";
import "./field-extras.css";

export interface ChecklistActions {
  prepare: WithKey<
    (input: {
      jobId: string;
      itemId: string;
      fileName: string;
      mimeType: string;
      size: number;
    }) => Promise<TicketResult<FieldExtrasErrorKey>>
  >;
  abandon: WithKey<(attachmentId: string) => Promise<FieldExtrasResult>>;
  remove: WithKey<(input: { attachmentId: string; reason: string }) => Promise<FieldExtrasResult>>;
}

const ACCEPT = Object.keys(CHECKLIST_EXTENSIONS).join(",");

/**
 * The photos a job must have before it can move on (Phase 3 section 12). On the field person's phone
 * (variant "phone") each photo has one big button that opens the camera; on the job sheet the same
 * list sits with the other order details. The database blocks the move itself; this only shows
 * what is taken and what is still to take.
 */
export function PhotoChecklistPanel({
  jobId,
  data,
  actions,
  variant = "desk",
}: {
  jobId: string;
  data: JobChecklist | null;
  actions: ChecklistActions;
  variant?: "desk" | "phone";
}) {
  const [, refreshAndWait] = useRefreshAndWait();
  const input = useRef<HTMLInputElement>(null);
  const [target, setTarget] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [errors, setErrors] = useState<FieldExtrasErrorKey[]>([]);
  const [tooBig, setTooBig] = useState<string | null>(null);
  const [removing, setRemoving] = useState<string | null>(null);
  const [reason, setReason] = useState("");
  if (!data || !data.items.length) return null;
  const phone = variant === "phone";

  const finish = async (
    fn: () => Promise<FieldExtrasResult | { ok: boolean; errors?: FieldExtrasErrorKey[] }>,
  ) => {
    setErrors([]);
    setTooBig(null);
    const r = await answered(fn);
    if (!r.ok) {
      setErrors(("errors" in r && r.errors ? r.errors : ["failed"]) as FieldExtrasErrorKey[]);
      return false;
    }
    // Busy until the new photo list shows, so a photo never seems to vanish (8.1 section 25.4).
    await refreshAndWait();
    return true;
  };

  const pick = (itemId: string) => {
    setTarget(itemId);
    input.current?.click();
  };

  const onFile = async (taken: File | undefined) => {
    if (input.current) input.current.value = "";
    const itemId = target;
    if (!taken || !itemId) return;
    if (isBigPhoto(taken)) setBusy(itemId);
    const file = await fitPhoto(taken);
    setBusy(null);
    if (file.size > CHECKLIST_MAX_BYTES) {
      setErrors([]);
      setTooBig(
        t("fieldExtras.checklist.tooBig", { size: (file.size / (1024 * 1024)).toFixed(1) }),
      );
      return;
    }
    if (!(file.type in CHECKLIST_EXTENSIONS)) return setErrors(["file_type_invalid"]);
    setBusy(itemId);
    await finish(() =>
      uploadDirect<FieldExtrasErrorKey>(
        (m: FileMeta) =>
          keyedAnswer(
            actions.prepare,
            "PhotoChecklistPanel.prepare",
          )({
            jobId,
            itemId,
            fileName: m.fileName,
            mimeType: m.mimeType,
            size: m.size,
          }),
        actions.abandon,
        { jobId, fileName: file.name, mimeType: file.type, size: file.size },
        file,
      ),
    );
    setBusy(null);
  };

  const titleId = `fx-checklist-${jobId}`;
  return (
    <section
      className={phone ? "field-section" : "jobs-panel"}
      aria-labelledby={titleId}
      data-testid="photo-checklist"
    >
      <div className="fx-item__head">
        <h2 id={titleId} className={phone ? "field-section__title" : "jobs-panel__title"}>
          {phone ? t("fieldExtras.checklist.phoneTitle") : t("fieldExtras.checklist.deskTitle")}
        </h2>
        <Badge
          tone={data.missing ? "warn" : "brand"}
          glyph={<Icon name={data.missing ? "alert" : "check"} size={12} />}
        >
          {data.missing ? t("fieldExtras.checklist.missing") : t("fieldExtras.checklist.done")}
        </Badge>
      </div>
      <p className={data.missing ? "fx-needed" : "fx-muted"} role="status">
        {data.missing === 0
          ? t("fieldExtras.checklist.allDone")
          : data.missing === 1
            ? t("fieldExtras.checklist.oneMissing")
            : t("fieldExtras.checklist.someMissing", { n: data.missing })}
      </p>
      <ul className="fx-list">
        {data.items.map((item) => {
          const full = item.photos.length >= CHECKLIST_PHOTOS_PER_ITEM;
          return (
            <li key={item.id} className="fx-item">
              <div className="fx-item__head">
                <strong>{item.label}</strong>
                <span className="fx-muted">
                  {t("fieldExtras.checklist.neededBefore", { stage: item.stage })}
                </span>
              </div>
              {item.photos.length ? (
                <ul className="fx-photos">
                  {item.photos.map((p) => (
                    <li key={p.id}>
                      {p.url ? (
                        <a
                          href={p.url}
                          target="_blank"
                          rel="noopener noreferrer"
                          aria-label={t("fieldExtras.checklist.viewLabel", { label: item.label })}
                        >
                          <ReservedImage
                            src={p.url}
                            alt={t("fieldExtras.checklist.photoAlt", { label: item.label })}
                            width={80}
                            height={80}
                          />
                        </a>
                      ) : (
                        <span className="fx-muted">{t("fieldExtras.checklist.notFinished")}</span>
                      )}
                      {p.canRemove ? (
                        <Button
                          size="sm"
                          variant="ghost"
                          disabled={busy !== null}
                          onClick={() => {
                            setReason("");
                            setErrors([]);
                            setRemoving(p.id);
                          }}
                        >
                          {t("fieldExtras.checklist.remove")}
                        </Button>
                      ) : null}
                    </li>
                  ))}
                </ul>
              ) : null}
              {data.canAdd && !full ? (
                phone ? (
                  <button
                    type="button"
                    className="fx-big"
                    disabled={busy !== null}
                    onClick={() => pick(item.id)}
                  >
                    {busy === item.id
                      ? t("fieldExtras.checklist.uploading")
                      : item.isDone
                        ? t("fieldExtras.checklist.retake")
                        : t("fieldExtras.checklist.take")}
                  </button>
                ) : (
                  <div className="fx-row">
                    <Button
                      variant="secondary"
                      disabled={busy !== null}
                      onClick={() => pick(item.id)}
                    >
                      {busy === item.id
                        ? t("fieldExtras.checklist.uploading")
                        : t("fieldExtras.checklist.choose")}
                    </Button>
                  </div>
                )
              ) : null}
            </li>
          );
        })}
      </ul>
      <input
        ref={input}
        type="file"
        accept={ACCEPT}
        capture={phone ? "environment" : undefined}
        hidden
        aria-label={t("fieldExtras.checklist.choose")}
        onChange={(e) => void onFile(e.target.files?.[0])}
      />
      {tooBig ? (
        <p role="alert" className="fx-needed">
          {tooBig}
        </p>
      ) : null}
      {!removing && errors.length ? (
        <div className="fx-errors" role="alert">
          {errors.map((e) => (
            <p key={e}>{t(`fieldExtras.errors.${e}`)}</p>
          ))}
        </div>
      ) : null}

      <Dialog
        open={removing !== null}
        title={t("fieldExtras.checklist.removeTitle")}
        onClose={() => setRemoving(null)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setRemoving(null)}>
              {t("fieldExtras.checklist.cancel")}
            </Button>
            <ActionButton
              variant="danger"
              disabled={busy !== null || !reason.trim()}
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              onAction={() =>
                finish(() =>
                  keyedAnswer(
                    actions.remove,
                    "PhotoChecklistPanel.remove",
                  )({ attachmentId: removing!, reason }),
                ).then((ok) => ok && setRemoving(null))
              }
            >
              {t("fieldExtras.checklist.remove")}
            </ActionButton>
          </>
        }
      >
        <Field
          label={t("fieldExtras.checklist.reason")}
          hint={t("fieldExtras.checklist.reasonHint")}
        >
          <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
        </Field>
        {errors.length ? (
          <div className="fx-errors" role="alert">
            {errors.map((e) => (
              <p key={e}>{t(`fieldExtras.errors.${e}`)}</p>
            ))}
          </div>
        ) : null}
      </Dialog>
    </section>
  );
}
