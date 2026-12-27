"use client";

import { useState } from "react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { FILE_FORMATS, fileName, type FileFormat } from "@/modules/reports/model";

/** The whole result as a file: every kind and every line, not only the ones on the page. */
export function ResultDownload({ id, from, to }: { id: string; from: string; to: string }) {
  const [busy, setBusy] = useState<FileFormat | null>(null);
  const [error, setError] = useState<string | null>(null);

  const ask = async (format: FileFormat) => {
    setBusy(format);
    setError(null);
    try {
      const answer = await fetch(`/api/matching/${id}/file`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ format }),
      });
      if (!answer.ok) {
        setError(
          t(
            answer.status === 401
              ? "matching.errors.not_signed_in"
              : answer.status === 403
                ? "matching.file.notAllowed"
                : "matching.errors.failed",
          ),
        );
        return;
      }
      const address = URL.createObjectURL(await answer.blob());
      const link = document.createElement("a");
      link.href = address;
      link.download = fileName(t("matching.file.title"), from, to, format);
      link.click();
      // Some phones read the file only after the press has ended.
      setTimeout(() => URL.revokeObjectURL(address), 60_000);
    } catch {
      setError(t("matching.errors.failed"));
    } finally {
      setBusy(null);
    }
  };

  return (
    <div className="match-download" role="group" aria-label={t("matching.file.download")}>
      <span className="match-muted">{t("matching.file.download")}</span>
      {FILE_FORMATS.map((format) => (
        <Button key={format} disabled={busy !== null} onClick={() => void ask(format)}>
          {busy === format ? t("matching.file.making") : t(`reports.download.${format}`)}
        </Button>
      ))}
      {error ? (
        <p className="match-error" role="alert">
          {error}
        </p>
      ) : null}
    </div>
  );
}
