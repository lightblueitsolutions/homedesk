"use client";

import { useState } from "react";
import { Download, LogOut } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { postJson } from "@/modules/access/ui/post";

/** The Owner's full download, and (for a company scheduled for removal) the only screen left. */
export function ExportScreen({ removal }: { removal: boolean }) {
  const [started, setStarted] = useState(false);
  function download() {
    setStarted(true);
    // A plain download link: the file streams straight to the browser's downloads.
    const link = document.createElement("a");
    link.href = "/api/export/company";
    link.download = "";
    link.click();
  }
  async function signOut() {
    await postJson("/api/auth/sign-out", { reason: "signed_out" });
    window.location.replace("/sign-in?reason=signed_out");
  }
  return (
    <div className="auth-form">
      {removal ? <p className="auth-note">{t("companyExport.removalNotice")}</p> : null}
      <p className="auth-help">{t("companyExport.intro")}</p>
      <Button variant="primary" icon={<Download size={18} />} onClick={download}>
        {t("companyExport.download")}
      </Button>
      {started ? (
        <p className="auth-note" role="status">
          {t("companyExport.preparing")}
        </p>
      ) : null}
      {removal ? (
        <Button variant="ghost" icon={<LogOut size={18} />} onClick={signOut}>
          {t("companyExport.signOut")}
        </Button>
      ) : null}
    </div>
  );
}
