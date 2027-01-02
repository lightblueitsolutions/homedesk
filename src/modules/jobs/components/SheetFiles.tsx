"use client";

import { useState, type ReactNode } from "react";
import { ActionButton, Button, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { type Sheet } from "../model";
import { Panel } from "./SheetPanels";

/** The photos and files of the order. The form that adds one stands below the list. */
export function FilesPanel({
  files,
  busy,
  isBroken,
  isArriving,
  onOpen,
  mayRemove,
  onRemove,
  children,
}: {
  files: Sheet["files"];
  busy: boolean;
  isBroken: (file: { id: string }) => boolean;
  isArriving: (file: { id: string }) => boolean;
  onOpen: (path: string) => void;
  mayRemove: (file: { id: string }) => boolean;
  onRemove: (id: string) => void;
  children?: ReactNode;
}) {
  return (
    <Panel title={t("jobs.sheet.filesTitle")}>
      {files.length ? (
        <ul className="jobs-files">
          {files.map((f) => (
            <li key={f.id}>
              <span>{t(`jobs.purpose.${f.purpose}`)}</span>
              <span className="jobs-muted">
                {f.file_name ?? ""}
                {isBroken(f) ? ` · ${t("jobs.uploads.notFinished")}` : null}
                {isArriving(f) ? ` · ${t("jobs.uploads.arriving")}` : null}
              </span>
              <span className="order-uploads__buttons">
                {isBroken(f) || isArriving(f) ? null : (
                  <Button size="sm" variant="ghost" onClick={() => onOpen(f.storage_path)}>
                    {t("jobs.sheet.view")}
                  </Button>
                )}
                {mayRemove(f) ? (
                  <Button size="sm" variant="ghost" disabled={busy} onClick={() => onRemove(f.id)}>
                    {t("jobs.sheet.removeFile")}
                  </Button>
                ) : null}
              </span>
            </li>
          ))}
        </ul>
      ) : (
        <p className="jobs-muted">{t("jobs.sheet.noFiles")}</p>
      )}
      {children}
    </Panel>
  );
}

export function UploadForm({
  jobId,
  busy,
  onUpload,
}: {
  jobId: string;
  busy: boolean;
  onUpload: (fd: FormData) => Promise<unknown> | void;
}) {
  const [purpose, setPurpose] = useState("job_photo");
  const [file, setFile] = useState<File | null>(null);
  return (
    <div className="jobs-upload">
      <Field label={t("jobs.sheet.filePurpose")}>
        <Select
          value={purpose}
          onChange={(e) => setPurpose(e.target.value)}
          options={["job_photo", "verification_photo", "proof_of_delivery"].map((p) => ({
            value: p,
            label: t(`jobs.purpose.${p}`),
          }))}
        />
      </Field>
      <Field label={t("jobs.sheet.file")} hint={t("jobs.sheet.fileHint")}>
        <input
          type="file"
          accept="image/jpeg,image/png,image/webp,image/heic,image/heif"
          className="cust-file"
          onChange={(e) => setFile(e.target.files?.[0] ?? null)}
        />
      </Field>
      <ActionButton
        variant="secondary"
        disabled={busy || !file}
        busyLabel={t("core.feel.sending")}
        onAction={() => {
          if (!file) return;
          const fd = new FormData();
          fd.set("jobId", jobId);
          fd.set("purpose", purpose);
          fd.set("file", file);
          return onUpload(fd);
        }}
      >
        {t("jobs.sheet.upload")}
      </ActionButton>
    </div>
  );
}
