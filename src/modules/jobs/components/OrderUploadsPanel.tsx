"use client";
import { fitPhoto } from "@/core/files/fit-photo";
import { useMakingPhoto } from "@/core/files/use-making-photo";
import { openStored } from "@/core/ui/no-connection";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRef, useState } from "react";
import { ActionButton, Badge, Button, Dialog, Icon, Input, useRefreshAndWait } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { JobsErrorKey, JobsResult } from "../model";
import {
  acceptFor,
  maxBytesFor,
  canAddMore,
  isAcceptedFile,
  type OrderUploads,
} from "../order-uploads";
import { ErrorList } from "./ErrorList";
import { metaOf, uploadDirect, type FileMeta, type UploadTicket } from "../direct-upload";

export interface OrderUploadActions {
  prepare: WithKey<(meta: FileMeta) => Promise<JobsResult<UploadTicket>>>;
  abandon: WithKey<(attachmentId: string) => Promise<JobsResult>>;
  remove: WithKey<(input: { attachmentId: string; reason: string }) => Promise<JobsResult>>;
  fileLink: (path: string) => Promise<string | null>;
}

/**
 * The photo or file a workspace asks for on its orders (Ibrahim, 23 Nov 2026; DL-400). Shown on the
 * job sheet and on the field person's phone. On the phone (variant "phone") the add button is
 * full width and opens the camera when only photos are asked for.
 */
export function OrderUploadsPanel({
  jobId,
  data,
  actions,
  variant = "desk",
}: {
  jobId: string;
  data: OrderUploads | null;
  actions: OrderUploadActions;
  variant?: "desk" | "phone";
}) {
  const [, refreshAndWait] = useRefreshAndWait();
  const input = useRef<HTMLInputElement>(null);
  const [sending, setBusy] = useState(false);
  const isMaking = useMakingPhoto();
  const busy = sending || isMaking;
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const [tooBig, setTooBig] = useState<string | null>(null);
  const [removing, setRemoving] = useState<string | null>(null);
  const [reason, setReason] = useState("");
  if (!data || !data.is_on) return null;

  const phone = variant === "phone";
  const run = async (fn: () => Promise<JobsResult>) => {
    setBusy(true);
    setErrors([]);
    setTooBig(null);
    const r = await answered(fn);
    if (!r.ok) {
      setBusy(false);
      setErrors(r.errors);
      return false;
    }
    // Busy until the new list shows, so the file never seems to vanish (section 25.4).
    await refreshAndWait();
    setBusy(false);
    return true;
  };

  const add = async (picked: File | undefined) => {
    if (input.current) input.current.value = "";
    if (!picked) return;
    setTooBig(null);
    const file = await fitPhoto(picked);
    if (file.size > maxBytesFor(data.max_file_mb)) {
      // Said before anything is sent, with both sizes, so the person knows what to do (DL-409).
      setErrors([]);
      setTooBig(
        t("jobs.uploads.tooBig", {
          size: (file.size / (1024 * 1024)).toFixed(1),
          mb: data.max_file_mb,
        }),
      );
      return;
    }
    if (!isAcceptedFile(data.file_kind, file.type, file.size, data.max_file_mb)) {
      setErrors(["file_type_invalid"]);
      return;
    }
    void run(() => uploadDirect(actions.prepare, actions.abandon, metaOf(jobId, file), file));
  };

  const view = (path: string) => void openStored(() => actions.fileLink(path));

  const titleId = `order-uploads-${jobId}`;
  return (
    <section
      className={phone ? "field-section order-uploads" : "jobs-panel order-uploads"}
      aria-labelledby={titleId}
      data-testid="order-uploads"
    >
      <div className="order-uploads__head">
        <h2 id={titleId} className={phone ? "field-section__title" : "jobs-panel__title"}>
          {t(`jobs.uploads.title.${data.file_kind}`)}
        </h2>
        <Badge
          tone={data.is_missing ? "warn" : data.is_mandatory ? "brand" : "neutral"}
          glyph={<Icon name={data.is_missing ? "alert" : "check"} size={12} />}
        >
          {data.is_mandatory ? t("jobs.uploads.mandatory") : t("jobs.uploads.optional")}
        </Badge>
      </div>
      {data.instruction ? <p className="order-uploads__instruction">{data.instruction}</p> : null}
      {data.is_mandatory ? (
        <p className={data.is_missing ? "order-uploads__needed" : "jobs-muted"}>
          {t("jobs.uploads.neededBefore", { stage: data.required_stage_name ?? "" })}
        </p>
      ) : null}

      {data.files.length ? (
        <ul className="jobs-files order-uploads__files">
          {data.files.map((f) => (
            <li key={f.id}>
              <span className="order-uploads__name">
                {f.file_name ?? t("jobs.uploads.file")}
                {f.by ? <span className="jobs-muted"> · {f.by}</span> : null}
                {!f.is_stored ? (
                  <span className="jobs-muted"> · {t("jobs.uploads.notFinished")}</span>
                ) : null}
              </span>
              <span className="order-uploads__buttons">
                {f.is_stored ? (
                  <Button size="sm" variant="ghost" onClick={() => view(f.storage_path)}>
                    {t("jobs.sheet.view")}
                  </Button>
                ) : null}
                {f.can_remove && !(data.is_locked && f.is_stored && !f.from_customer) ? (
                  <Button
                    size="sm"
                    variant="ghost"
                    disabled={busy}
                    onClick={() => {
                      setReason("");
                      setErrors([]);
                      setRemoving(f.id);
                    }}
                  >
                    {t("jobs.uploads.remove")}
                  </Button>
                ) : null}
              </span>
            </li>
          ))}
        </ul>
      ) : (
        <p className="jobs-muted">{t("jobs.uploads.none")}</p>
      )}
      {data.is_locked ? <p className="jobs-muted">{t("jobs.uploads.locked")}</p> : null}

      {canAddMore(data) ? (
        <>
          {phone ? (
            <button
              type="button"
              className="field-button order-uploads__add"
              onClick={() => input.current?.click()}
              disabled={busy}
            >
              {busy ? t("jobs.uploads.uploading") : t(`jobs.uploads.add.${data.file_kind}`)}
            </button>
          ) : (
            <div className="order-uploads__add">
              <ActionButton
                variant="secondary"
                busy={busy}
                busyLabel={t("jobs.uploads.uploading")}
                doneLabel={false}
                onAction={() => input.current?.click()}
              >
                {t(`jobs.uploads.add.${data.file_kind}`)}
              </ActionButton>
            </div>
          )}
          <input
            ref={input}
            type="file"
            accept={acceptFor(data.file_kind)}
            capture={phone && data.file_kind === "photo" ? "environment" : undefined}
            hidden
            aria-label={t(`jobs.uploads.add.${data.file_kind}`)}
            onChange={(e) => void add(e.target.files?.[0])}
          />
          <p className="jobs-muted">
            {t(`jobs.uploads.hint.${data.file_kind}`, { n: data.max_files, mb: data.max_file_mb })}
          </p>
        </>
      ) : data.can_add ? (
        <p className="jobs-muted">{t("jobs.uploads.full", { n: data.max_files })}</p>
      ) : null}
      {tooBig ? (
        <p role="alert" className="order-uploads__needed">
          {tooBig}
        </p>
      ) : null}
      {!removing ? <ErrorList errors={errors} /> : null}

      <Dialog
        open={removing !== null}
        title={t("jobs.uploads.removeTitle")}
        onClose={() => setRemoving(null)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setRemoving(null)}>
              {t("jobs.common.cancel")}
            </Button>
            <ActionButton
              variant="danger"
              disabled={!reason.trim()}
              busy={busy}
              doneLabel={false}
              onAction={() =>
                run(() =>
                  keyedAnswer(
                    actions.remove,
                    "OrderUploadsPanel.remove",
                  )({ attachmentId: removing!, reason }),
                ).then((ok) => ok && setRemoving(null))
              }
            >
              {t("jobs.uploads.remove")}
            </ActionButton>
          </>
        }
      >
        <div className="jobs-upload">
          <Field label={t("jobs.uploads.reason")} hint={t("jobs.uploads.reasonHint")}>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
          <ErrorList errors={errors} />
        </div>
      </Dialog>
    </section>
  );
}
