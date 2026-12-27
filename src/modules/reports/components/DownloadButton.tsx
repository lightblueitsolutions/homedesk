"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { Download, FileSpreadsheet, FileText, Sheet } from "lucide-react";
import { t } from "@/core/i18n";
import { keyedAnswer } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import { ActionButton, Button, Dialog, useSoftNavigate } from "@/core/ui";
import {
  errorText,
  FILE_FORMATS,
  type FileFormat,
  type ReportFile,
  type ReportFilters,
} from "../model";
import { askFile, myFiles, openFile } from "../server/actions";
import "./reports.css";

const ICONS = { pdf: FileText, xlsx: Sheet, csv: FileSpreadsheet } as const;
/** After this long the person is told they can go on with other work. */
const LONG_MS = 20_000;

type Step =
  | { at: "choose"; error?: string }
  | { at: "waiting"; id: string; long: boolean }
  | { at: "ready"; file: ReportFile; error?: string };

/** Sends the browser to the file. The page stays: the answer is a download, not a page. */
const go = (url: string) => window.location.assign(url);

/**
 * Download as PDF, Excel or CSV. The file is made in the background from every row of the report, is
 * kept for 24 hours and opens only for the person who asked, after their rights are checked again
 * (docs/reports.md section 3). Shown only to people who may download; the database checks it again.
 */
export function DownloadButton({
  reportKey,
  filters,
  savedId,
  name,
  label,
}: {
  reportKey: string;
  filters: ReportFilters;
  savedId?: string;
  /** An own report's name, for the name of the file. */
  name?: string;
  label?: string;
}) {
  const formats = useFormats();
  const [, navigate] = useSoftNavigate();
  const [open, setOpen] = useState(false);
  const [step, setStep] = useState<Step>({ at: "choose" });
  const [asking, setAsking] = useState<FileFormat | null>(null);

  const openNow = useCallback(
    async (file: ReportFile) => {
      const r = await keyedAnswer(openFile, "DownloadButton.openFile")({ id: file.id, name });
      if (r.ok) go(r.data.url);
      setStep({ at: "ready", file, error: r.ok ? undefined : errorText(r.error) });
    },
    [name],
  );

  const waiting = open && step.at === "waiting" ? step : null;
  const waitId = waiting?.id;
  useEffect(() => {
    if (!waitId) return;
    const since = Date.now();
    let stop = false;
    let timer: ReturnType<typeof setTimeout>;
    const look = async () => {
      const file = await myFiles()
        .then((files) => files.find((f) => f.id === waitId))
        .catch(() => undefined);
      if (stop) return;
      if (file?.status === "ready") return void openNow(file);
      if (file?.status === "failed" || file?.status === "expired")
        return setStep({ at: "choose", error: errorText(file.error) });
      const long = Date.now() - since > LONG_MS;
      if (long) setStep({ at: "waiting", id: waitId, long });
      timer = setTimeout(look, long ? 5_000 : 1_500);
    };
    timer = setTimeout(look, 1_000);
    return () => {
      stop = true;
      clearTimeout(timer);
    };
  }, [waitId, openNow]);

  const ask = async (format: FileFormat) => {
    if (asking) return;
    setAsking(format);
    try {
      const r = await keyedAnswer(
        askFile,
        "DownloadButton.askFile",
      )({ key: reportKey, format, filters, savedId });
      setStep(
        r.ok
          ? { at: "waiting", id: r.data.id, long: false }
          : { at: "choose", error: errorText(r.error) },
      );
    } catch {
      setStep({ at: "choose", error: errorText("failed") });
    } finally {
      setAsking(null);
    }
  };
  const start = () => {
    setStep({ at: "choose" });
    setOpen(true);
  };
  const close = () => setOpen(false);

  return (
    <>
      <Button icon={<Download size={16} aria-hidden="true" />} onClick={start}>
        {label ?? t("reports.download.button")}
      </Button>
      <Dialog
        open={open}
        title={t("reports.download.title")}
        onClose={close}
        footer={
          <Button
            onClick={() => {
              close();
              navigate("/reports/files");
            }}
          >
            {t("reports.download.myFiles")}
          </Button>
        }
      >
        <div className="rp-download" aria-live="polite">
          {step.at === "choose" ? (
            <>
              <p className="cr-muted">{t("reports.download.what")}</p>
              {step.error ? (
                <p className="rp-error" role="alert">
                  {step.error}
                </p>
              ) : null}
              <ul className="rp-formats">
                {FILE_FORMATS.map((f) => {
                  const Mark = ICONS[f];
                  return (
                    <li key={f}>
                      <button
                        type="button"
                        className="rp-format hd-focusable"
                        disabled={asking !== null}
                        aria-busy={asking === f}
                        onClick={() => void ask(f)}
                      >
                        <Mark size={22} aria-hidden="true" />
                        <span className="rp-format__text">
                          <strong>{t(`reports.download.${f}`)}</strong>
                          <span>{t(`reports.download.${f}Hint`)}</span>
                        </span>
                      </button>
                    </li>
                  );
                })}
              </ul>
              <p className="cr-muted rp-small">{t("reports.download.recorded")}</p>
            </>
          ) : null}
          {step.at === "waiting" ? (
            <p className="rp-waiting">
              <span className="rp-spinner" aria-hidden="true" />
              <span>{t(step.long ? "reports.download.longer" : "reports.download.preparing")}</span>
            </p>
          ) : null}
          {step.at === "ready" ? (
            <>
              <p>
                {t("reports.download.ready", {
                  rows: formats.count(step.file.rows ?? 0),
                })}
              </p>
              {step.error ? (
                <p className="rp-error" role="alert">
                  {step.error}
                </p>
              ) : null}
              <ActionButton
                variant="primary"
                doneLabel={false}
                busyLabel={t("core.feel.loading")}
                onAction={() => openNow(step.file)}
              >
                {t("reports.download.open")}
              </ActionButton>
            </>
          ) : null}
        </div>
      </Dialog>
    </>
  );
}

/** A link to the person's files that looks like the button beside it. */
export function MyFilesLink() {
  return (
    <Link href="/reports/files" className="hd-btn hd-btn--secondary">
      {t("reports.download.myFiles")}
    </Link>
  );
}
