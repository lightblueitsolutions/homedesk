"use client";

import { fitPhoto } from "@/core/files/fit-photo";
import { useMakingPhoto } from "@/core/files/use-making-photo";
import { useFormats } from "@/core/regional/RegionalProvider";
import { useEffect, useRef, useState } from "react";
import { ActionButton, Button, Dialog, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { openStored } from "@/core/ui/no-connection";
import { Field } from "@/modules/customers/components/Field";
import {
  metaOf,
  uploadDirect,
  type FileMeta,
  type UploadTicket,
} from "@/modules/jobs/direct-upload";
import type { WithKey } from "@/core/idempotency/keyed";
import {
  BILL_PHOTO_EXTENSIONS,
  BILL_PHOTO_MAX_BYTES,
  photoAnswer,
  toPaise,
  type BillPhoto,
  type BillPhotos,
  type MoneyErrorKey,
  type MoneyResult,
} from "../model";
import type { BillPhotoResult } from "../bill-photo/check";
import { MoneyErrors, MoneySection, useAction } from "./shared";

export interface BillPhotoActions {
  prepare: WithKey<(meta: FileMeta) => Promise<MoneyResult<UploadTicket>>>;
  abandon: WithKey<(attachmentId: string) => Promise<MoneyResult<unknown>>>;
  remove: (input: { attachmentId: string; reason: string }) => Promise<MoneyResult<unknown>>;
  /** What the browser read on the photo (DL-5734): a hint the office can look at. */
  sendCheck: (input: {
    attachmentId: string;
    answer: BillPhotoResult["answer"];
    readAmount: string | null;
    numberSeen: boolean;
  }) => Promise<MoneyResult<unknown>>;
  fileLink: (path: string) => Promise<string | null>;
}

/**
 * Photos or PDF files of the order's bill (DL-5730), for those who may see its money, also after
 * the order is completed. When the company's check is on (DL-5741; off at the start), a new photo is
 * compared with the typed bill after it is saved; the answer never stops or changes anything.
 */
export function BillPhotosPanel({
  jobId,
  data,
  bill,
  currency,
  actions,
}: {
  jobId: string;
  data: BillPhotos | null;
  /** The order's one bill, to compare a photo with; null when there is none or more than one. */
  bill: { amount: number; number: string } | null;
  currency: string;
  actions: BillPhotoActions;
}) {
  const input = useRef<HTMLInputElement>(null);
  const { busy: isSending, errors, setErrors, run } = useAction();
  const isMaking = useMakingPhoto();
  const busy = isSending || isMaking;
  const [removing, setRemoving] = useState<string | null>(null);
  const [reason, setReason] = useState("");
  const [reading, setReading] = useState(false);
  const [read, setRead] = useState<(BillPhotoResult & { attachmentId: string }) | null>(null);
  const formats = useFormats();
  // Sending and reading take seconds, and the bill or the switch can change meanwhile.
  const latest = useRef({ isOn: false, bill });
  useEffect(() => {
    latest.current = { isOn: data?.is_check_on ?? false, bill };
  });
  if (!data) return null;
  const money = (n: number) => formats.money(n, currency);

  const compare = async (attachmentId: string, file: File) => {
    const { isOn, bill: typed } = latest.current;
    if (!isOn || !typed || !file.type.startsWith("image/")) return;
    setReading(true);
    const result = await import("../bill-photo/check")
      .then(({ checkBillPhoto }) => checkBillPhoto(file, typed))
      .catch((): BillPhotoResult => ({ answer: "unread", amount: null, numberSeen: false }));
    setReading(false);
    setRead({ ...result, attachmentId });
    const now = latest.current.bill;
    if (!now) return;
    const isSame = result.amount !== null && toPaise(result.amount) === toPaise(now.amount);
    // Only a hint: a failure to save it changes nothing for the person.
    await actions
      .sendCheck({
        attachmentId,
        answer: result.amount === null ? "unread" : isSame ? "matches" : "differs",
        readAmount: result.amount === null ? null : String(result.amount),
        numberSeen: result.numberSeen,
      })
      .catch(() => undefined);
  };

  const add = async (taken: File | undefined) => {
    if (input.current) input.current.value = "";
    if (!taken) return;
    setRead(null);
    const file = await fitPhoto(taken);
    if (!(file.type in BILL_PHOTO_EXTENSIONS)) return setErrors(["file_type_invalid"]);
    if (file.size > BILL_PHOTO_MAX_BYTES) return setErrors(["file_too_big"]);
    let id: string | null = null;
    const done = await run(() =>
      uploadDirect<MoneyErrorKey>(
        async (meta, key) => {
          const ticket = await actions.prepare(meta, key);
          if (ticket.ok) id = ticket.data.attachmentId;
          return ticket;
        },
        actions.abandon,
        metaOf(jobId, file),
        file,
      ).then((r) => (r.ok ? { ok: true as const, data: true } : r)),
    );
    if (done && id) await compare(id, taken);
  };

  const view = (path: string) => void openStored(() => actions.fileLink(path));

  /** The answer beside a photo: the one just read, before the server's own list carries it. */
  const answerOf = (p: BillPhoto) => {
    const isFresh = read?.attachmentId === p.id;
    const check = isFresh
      ? { answer: read.answer, read_amount: read.amount, bill_amount: bill?.amount ?? 0 }
      : p.check;
    const answer = data.is_check_on ? photoAnswer(check, bill) : null;
    if (!answer) return null;
    return (
      <span
        className={`money-note${answer === "differs" ? " money-note--bad" : ""}`}
        role={isFresh ? "status" : undefined}
      >
        {t(`money.billPhotos.${answer}`, {
          read: money(check?.read_amount ?? 0),
          bill: money(bill?.amount ?? 0),
        })}
        {isFresh && read.numberSeen ? ` ${t("money.billPhotos.numberSeen")}` : null}
      </span>
    );
  };

  return (
    <MoneySection title={t("money.billPhotos.title")}>
      {data.is_check_on ? <p className="money-muted">{t("money.billPhotos.checkHint")}</p> : null}
      {data.photos.length ? (
        <ul className="money-list">
          {data.photos.map((p) => (
            <li key={p.id} className="money-item">
              <div className="money-item__main">
                <span className="money-strong">{p.file_name}</span>
                {p.by ? <span className="money-muted">{p.by}</span> : null}
                {!p.is_stored ? (
                  <span className="money-muted">{t("money.billPhotos.notFinished")}</span>
                ) : null}
                {answerOf(p)}
              </div>
              <div className="money-actions">
                {p.is_stored ? (
                  <Button size="sm" variant="ghost" onClick={() => view(p.storage_path)}>
                    {t("money.billPhotos.view")}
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
                    {t("money.billPhotos.remove")}
                  </Button>
                ) : null}
              </div>
            </li>
          ))}
        </ul>
      ) : (
        <p className="money-muted">{t("money.billPhotos.none")}</p>
      )}

      {data.can_add ? (
        <>
          <div className="money-actions">
            <ActionButton
              variant="secondary"
              busy={busy && !removing}
              busyLabel={t("money.billPhotos.uploading")}
              doneLabel={false}
              disabled={reading}
              onAction={() => input.current?.click()}
            >
              {t("money.billPhotos.add")}
            </ActionButton>
          </div>
          <input
            ref={input}
            type="file"
            accept={Object.keys(BILL_PHOTO_EXTENSIONS).join(",")}
            hidden
            aria-label={t("money.billPhotos.add")}
            onChange={(e) => void add(e.target.files?.[0])}
          />
          <p className="money-muted">{t("money.billPhotos.hint", { n: data.max_photos })}</p>
        </>
      ) : data.can_change ? (
        <p className="money-muted">{t("money.billPhotos.full", { n: data.max_photos })}</p>
      ) : null}

      {reading ? (
        <p className="money-muted" role="status">
          {t("money.billPhotos.reading")}
        </p>
      ) : null}
      {!removing ? <MoneyErrors errors={errors} /> : null}

      <Dialog
        open={removing !== null}
        title={t("money.billPhotos.removeTitle")}
        onClose={() => setRemoving(null)}
        footer={
          <div className="money-actions money-actions--end">
            <Button variant="ghost" onClick={() => setRemoving(null)}>
              {t("money.common.back")}
            </Button>
            <ActionButton
              variant="danger"
              busy={busy}
              doneLabel={false}
              disabled={!reason.trim()}
              onAction={() =>
                run(() => actions.remove({ attachmentId: removing!, reason })).then(
                  (r) => r !== null && setRemoving(null),
                )
              }
            >
              {t("money.billPhotos.remove")}
            </ActionButton>
          </div>
        }
      >
        <div className="money-form">
          <Field label={t("money.common.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
          <MoneyErrors errors={errors} />
        </div>
      </Dialog>
    </MoneySection>
  );
}
