"use client";

import { useRouter } from "next/navigation";
import { useRef, useState } from "react";
import { fitPhoto } from "@/core/files/fit-photo";
import { useMakingPhoto } from "@/core/files/use-making-photo";
import { ActionButton, Button, Card } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import {
  metaOf,
  uploadDirect,
  type FileMeta,
  type UploadTicket,
} from "@/modules/jobs/direct-upload";
import {
  FILE_ACCEPT,
  FILE_EXTENSIONS,
  FILE_MAX_BYTES,
  type ApprovalFile,
  type RecurringErrorKey,
  type RecurringResult,
} from "../model";
import { ReasonAsk, RecurringErrors } from "./parts";

type PlanDone = RecurringResult<{ plan_id: string }>;

export interface FileActions {
  prepare: WithKey<(meta: FileMeta) => Promise<RecurringResult<UploadTicket>>>;
  finish: WithKey<(planId: string, attachmentId: string) => Promise<PlanDone>>;
  remove: WithKey<(planId: string, attachmentId: string, reason: string) => Promise<PlanDone>>;
  link: (storagePath: string) => Promise<string | null>;
}

/** The photo or document that shows the customer agreed: one per recurring order, private. */
export function ApprovalCard({
  planId,
  file,
  canChange,
  actions,
}: {
  planId: string;
  file: ApprovalFile | null;
  canChange: boolean;
  actions: FileActions;
}) {
  const router = useRouter();
  const formats = useFormats();
  const input = useRef<HTMLInputElement>(null);
  const [sending, setBusy] = useState(false);
  const isMaking = useMakingPhoto();
  const busy = sending || isMaking;
  const [errors, setErrors] = useState<RecurringErrorKey[]>([]);
  const [closed, setClosed] = useState(false);
  const [asking, setAsking] = useState(false);

  const send = async (picked: File | undefined) => {
    if (!picked) return;
    const f = await fitPhoto(picked);
    if (!FILE_EXTENSIONS[f.type]) return setErrors(["file_type_invalid"]);
    if (f.size > FILE_MAX_BYTES) return setErrors(["file_too_big"]);
    setBusy(true);
    setErrors([]);
    // An upload that did not arrive leaves its record, which the clean-up takes away: it was never
    // made the approval, so it shows nowhere.
    const up = await uploadDirect(
      actions.prepare,
      async (id, key) => actions.remove(planId, id, t("recurring.errors.file_not_found"), key),
      metaOf(planId, f),
      f,
    ).catch(() => ({ ok: false, errors: ["failed" as const] }) as const);
    const r = up.ok
      ? await keyedAnswer(actions.finish, "ApprovalCard.finish")(planId, up.attachmentId)
      : up;
    setBusy(false);
    if (input.current) input.current.value = "";
    if (!r.ok) return setErrors([...r.errors]);
    router.refresh();
  };

  const open = async () => {
    if (!file) return;
    setClosed(false);
    const tab = window.open("", "_blank");
    const url = await actions.link(file.storage_path).catch(() => null);
    if (!url || !tab) {
      tab?.close();
      return setClosed(true);
    }
    tab.opener = null;
    tab.location.href = url;
  };

  return (
    <Card title={t("recurring.file.title")}>
      <div className="rec-stack">
        {file ? (
          <div className="rec-line">
            <span className="rec-line__main">
              <strong>{file.file_name || t("recurring.file.noName")}</strong>
              <span className="cmp-muted">
                {t("recurring.file.addedOn", { date: formats.date(file.at) })}
              </span>
            </span>
            <span className="rec-line__buttons">
              <ActionButton
                variant="secondary"
                busyLabel={t("core.feel.working")}
                doneLabel={false}
                onAction={open}
              >
                {t("recurring.file.open")}
              </ActionButton>
              {canChange ? (
                <Button variant="ghost" onClick={() => setAsking(true)}>
                  {t("recurring.file.remove")}
                </Button>
              ) : null}
            </span>
          </div>
        ) : (
          <p className="cmp-muted">{t("recurring.file.none")}</p>
        )}
        {closed ? (
          <p className="cmp-error" role="alert">
            {t("recurring.file.cannotOpen")}
          </p>
        ) : null}
        <RecurringErrors errors={errors} />
        {canChange ? (
          <div className="rec-file">
            <input
              ref={input}
              type="file"
              tabIndex={-1}
              accept={FILE_ACCEPT}
              aria-label={t("recurring.file.title")}
              onChange={(e) => void send(e.target.files?.[0])}
            />
            <ActionButton
              variant="secondary"
              busy={busy}
              busyLabel={t("recurring.file.uploading")}
              doneLabel={false}
              onAction={() => input.current?.click()}
            >
              {t(file ? "recurring.file.replace" : "recurring.file.add")}
            </ActionButton>
          </div>
        ) : null}
        <p className="cmp-muted">{t("recurring.file.hint")}</p>
      </div>
      {asking && file ? (
        <ReasonAsk
          title={t("recurring.dialog.removeFileTitle")}
          text={t("recurring.dialog.removeFileText")}
          confirmLabel={t("recurring.file.remove")}
          danger
          onClose={() => setAsking(false)}
          onConfirm={async (reason) => {
            const r = await keyedAnswer(actions.remove, "ApprovalCard.remove")(
              planId,
              file.id,
              reason,
            );
            if (r.ok) router.refresh();
            return r;
          }}
        />
      ) : null}
    </Card>
  );
}
