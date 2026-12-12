"use client";

import { useRef, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import type { LogoResult } from "./actions";
import type { LogoTarget } from "./model";
import "./logos.css";

/**
 * The square logo of the company (standard 6.1 §2.3) or of one location (§3.3). A location with no
 * logo of its own shows the company's. Only people who may change it see the buttons.
 */
export function LogoPanel({
  target,
  branchId = null,
  src,
  fallbackSrc = null,
  canEdit,
  upload,
  remove,
}: {
  target: LogoTarget;
  branchId?: string | null;
  src: string | null;
  fallbackSrc?: string | null;
  canEdit: boolean;
  upload: (form: FormData) => Promise<LogoResult>;
  remove: (target: string, branchId: string | null) => Promise<LogoResult>;
}) {
  const router = useRouter();
  const file = useRef<HTMLInputElement>(null);
  const [busy, startTransition] = useTransition();
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);
  const shown = src ?? fallbackSrc;
  const titleId = `logo-${target}-title`;

  function run(job: () => Promise<LogoResult>) {
    setError(null);
    setSaved(false);
    startTransition(async () => {
      const r = await job();
      if (r.ok) {
        setSaved(true);
        router.refresh();
      } else setError(r.error);
    });
  }

  function onFile(f: File | undefined) {
    if (!f) return;
    const form = new FormData();
    form.set("target", target);
    if (branchId) form.set("branchId", branchId);
    form.set("file", f);
    run(() => upload(form));
    if (file.current) file.current.value = "";
  }

  return (
    <section className="adm-panel" aria-labelledby={titleId}>
      <h2 className="adm-panel__title" id={titleId}>
        {t(`access.logos.${target}Title`)}
      </h2>
      <p className="adm-muted">{t(`access.logos.${target}Hint`)}</p>
      <div className="logo-row">
        <div className="logo-box">
          {shown ? (
            // eslint-disable-next-line @next/next/no-img-element -- a private, already small file
            <img src={shown} alt={t(`access.logos.${target}Alt`)} width={96} height={96} />
          ) : (
            <span className="logo-box__empty">{t("access.logos.none")}</span>
          )}
        </div>
        <div className="logo-side">
          {!src && fallbackSrc ? (
            <p className="adm-muted">{t("access.logos.usesCompany")}</p>
          ) : null}
          {canEdit ? (
            <>
              <p className="adm-muted">{t("access.logos.rules")}</p>
              <div className="adm-buttons">
                <Button variant="secondary" disabled={busy} onClick={() => file.current?.click()}>
                  {src ? t("access.logos.replace") : t("access.logos.upload")}
                </Button>
                {src ? (
                  <Button
                    variant="ghost"
                    disabled={busy}
                    onClick={() => run(() => remove(target, branchId))}
                  >
                    {t("access.logos.remove")}
                  </Button>
                ) : null}
              </div>
              <input
                ref={file}
                type="file"
                accept="image/png,image/jpeg,image/webp"
                hidden
                aria-label={t("access.logos.upload")}
                onChange={(e) => onFile(e.target.files?.[0])}
              />
            </>
          ) : null}
        </div>
      </div>
      {error ? (
        <p className="logo-error" role="alert">
          {t(`access.logos.errors.${error}`)}
        </p>
      ) : null}
      {saved ? (
        <p className="adm-note" role="status">
          {t("access.logos.saved")}
        </p>
      ) : null}
    </section>
  );
}
