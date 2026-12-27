"use client";
import { fitPhoto } from "@/core/files/fit-photo";
import { useMakingPhoto } from "@/core/files/use-making-photo";
import { openStored } from "@/core/ui/no-connection";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useRef, useState } from "react";
import { Button, Card, Dialog, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  metaOf,
  uploadDirect,
  type FileMeta,
  type UploadTicket,
} from "@/modules/jobs/direct-upload";
import {
  COMPLAINT_PHOTO_ACCEPT,
  photoRefusal,
  type ComplaintErrorKey,
  type ComplaintPhotos,
  type ComplaintsResult,
} from "../model";
import { ComplaintsErrors } from "./ComplaintsErrors";
import { photoRefusalText } from "./photo-refusal";
import "./complaints.css";

export interface PhotoActions {
  prepare: WithKey<(meta: FileMeta) => Promise<ComplaintsResult<UploadTicket>>>;
  abandon: WithKey<(attachmentId: string) => Promise<ComplaintsResult>>;
  remove: WithKey<(input: { attachmentId: string; reason: string }) => Promise<ComplaintsResult>>;
  link: (path: string) => Promise<string | null>;
}

/**
 * The photos of a complaint (Phase 3 section 10, DL-1320). Anyone who may see the complaint sees
 * them; only people who manage complaints in the branch add or remove, and a closed complaint is
 * final. The database checks every rule again; this screen only says things early.
 */
export function ComplaintPhotosPanel({
  complaintId,
  data,
  actions,
  closed,
}: {
  complaintId: string;
  data: ComplaintPhotos;
  actions: PhotoActions;
  closed: boolean;
}) {
  const router = useRouter();
  const input = useRef<HTMLInputElement>(null);
  const [sending, setBusy] = useState(false);
  const isMaking = useMakingPhoto();
  const busy = sending || isMaking;
  const [errors, setErrors] = useState<ComplaintErrorKey[]>([]);
  const [refused, setRefused] = useState<string | null>(null);
  const [removing, setRemoving] = useState<string | null>(null);
  const [reason, setReason] = useState("");

  const run = async (fn: () => Promise<ComplaintsResult<unknown>>) => {
    setBusy(true);
    setErrors([]);
    setRefused(null);
    const r = await answered(fn);
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return false;
    }
    router.refresh();
    return true;
  };

  const add = async (picked: File | undefined) => {
    if (input.current) input.current.value = "";
    if (!picked) return;
    const file = await fitPhoto(picked);
    if (photoRefusal(file)) {
      setErrors([]);
      setRefused(photoRefusalText(file));
      return;
    }
    void run(() =>
      uploadDirect<ComplaintErrorKey>(
        actions.prepare,
        actions.abandon,
        metaOf(complaintId, file),
        file,
      ),
    );
  };

  const view = (path: string) => void openStored(() => actions.link(path));

  // Nothing to show to someone who cannot add and has nothing to look at.
  if (!data.photos.length && !data.can_add && !closed) return null;

  return (
    <Card title={t("complaints.photos.title")}>
      <div className="cmp-detail" data-testid="complaint-photos">
        {data.photos.length ? (
          <ul className="cmp-photos">
            {data.photos.map((p) => (
              <li key={p.id}>
                <span className="cmp-photos__name">
                  {p.file_name ?? t("complaints.photos.title")}
                  {p.by ? <span className="cmp-muted"> · {p.by}</span> : null}
                  {!p.is_stored ? (
                    <span className="cmp-muted"> · {t("complaints.photos.notFinished")}</span>
                  ) : null}
                </span>
                <span className="cmp-photos__buttons">
                  {p.is_stored ? (
                    <Button size="sm" variant="ghost" onClick={() => view(p.storage_path)}>
                      {t("complaints.photos.view")}
                    </Button>
                  ) : null}
                  {p.can_remove ? (
                    <Button
                      size="sm"
                      variant="ghost"
                      disabled={busy}
                      onClick={() => {
                        setReason("");
                        setErrors([]);
                        setRemoving(p.id);
                      }}
                    >
                      {t("complaints.photos.remove")}
                    </Button>
                  ) : null}
                </span>
              </li>
            ))}
          </ul>
        ) : (
          <p className="cmp-muted">{t("complaints.photos.none")}</p>
        )}

        {closed ? <p className="cmp-muted">{t("complaints.photos.closedNote")}</p> : null}

        {data.can_add ? (
          <>
            <div>
              <Button variant="secondary" disabled={busy} onClick={() => input.current?.click()}>
                {busy ? t("complaints.photos.uploading") : t("complaints.photos.add")}
              </Button>
            </div>
            <input
              ref={input}
              type="file"
              accept={COMPLAINT_PHOTO_ACCEPT}
              hidden
              aria-label={t("complaints.photos.add")}
              onChange={(e) => void add(e.target.files?.[0])}
            />
            <p className="cmp-muted">
              {t("complaints.photos.hint", { n: data.max_photos, mb: data.max_file_mb })}
            </p>
          </>
        ) : !closed && data.photos.length >= data.max_photos ? (
          <p className="cmp-muted">{t("complaints.photos.full", { n: data.max_photos })}</p>
        ) : null}
        {refused ? (
          <p role="alert" className="cmp-error">
            {refused}
          </p>
        ) : null}
        {!removing ? <ComplaintsErrors errors={errors} /> : null}
      </div>

      <Dialog
        open={removing !== null}
        title={t("complaints.photos.removeTitle")}
        onClose={() => setRemoving(null)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setRemoving(null)}>
              {t("complaints.common.cancel")}
            </Button>
            <Button
              variant="danger"
              disabled={busy || !reason.trim()}
              onClick={() =>
                void run(() =>
                  keyedAnswer(
                    actions.remove,
                    "ComplaintPhotosPanel.remove",
                  )({ attachmentId: removing!, reason }),
                ).then((ok) => ok && setRemoving(null))
              }
            >
              {t("complaints.photos.remove")}
            </Button>
          </>
        }
      >
        <div className="cmp-detail">
          <Field label={t("complaints.photos.reason")} hint={t("complaints.photos.reasonHint")}>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
          <ComplaintsErrors errors={errors} />
        </div>
      </Dialog>
    </Card>
  );
}
