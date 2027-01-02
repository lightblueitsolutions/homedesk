"use client";

import { useEffect, useState } from "react";
import { Button, Toggle } from "@/core/ui";
import { CopyButton } from "@/core/ui/copy-button";
import { t } from "@/core/i18n";

/**
 * Ten new backup codes, shown once (standard 8.1 §5.7, DL-5869). They stay on the screen until the
 * person says that they saved them, and closing the page before that asks first.
 */
export function BackupCodes({ codes, onSaved }: { codes: string[]; onSaved: () => void }) {
  const [saved, setSaved] = useState(false);

  useEffect(() => {
    const ask = (e: BeforeUnloadEvent) => e.preventDefault();
    window.addEventListener("beforeunload", ask);
    return () => window.removeEventListener("beforeunload", ask);
  }, []);

  function download() {
    const url = URL.createObjectURL(new Blob([`${codes.join("\n")}\n`], { type: "text/plain" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = "homedesk-backup-codes.txt";
    a.click();
    URL.revokeObjectURL(url);
  }

  return (
    <div className="app-stack">
      <p className="auth-card__line">{t("access.twoFactor.backupShownOnce")}</p>
      <ul className="tf-codes">
        {codes.map((c) => (
          <li key={c}>{c}</li>
        ))}
      </ul>
      <div className="tf-actions">
        <CopyButton value={codes.join("\n")} what={t("access.twoFactor.backupWhat")} />
        <Button variant="ghost" size="sm" onClick={download}>
          {t("access.twoFactor.backupDownload")}
        </Button>
      </div>
      <Toggle checked={saved} onChange={setSaved} label={t("access.twoFactor.backupSaved")} />
      <div>
        <Button variant="primary" onClick={onSaved} disabled={!saved}>
          {t("access.twoFactor.backupFinish")}
        </Button>
      </div>
    </div>
  );
}
