"use client";

import { useCallback, useEffect, useState } from "react";
import { t } from "@/core/i18n";
import { keyedAnswer } from "@/core/idempotency/keyed";
import { useFormats } from "@/core/regional/RegionalProvider";
import { useSoftRefresh } from "@/core/shell/soft-refresh";
import { ActionButton, Badge, PageHeader, toast } from "@/core/ui";
import {
  EmptyState,
  ReportTable,
  type ReportColumn,
} from "@/modules/campaign-reports/components/ReportParts";
import { errorText, fileTitle, periodText, type ReportFile, type Words } from "../model";
import { myFiles, openFile } from "../server/actions";
import { BackToReports } from "./ReportScreen";
import "@/modules/campaign-reports/components/campaign-reports.css";
import "./reports.css";

const TONES = {
  queued: "neutral",
  preparing: "neutral",
  ready: "brand",
  failed: "danger",
  expired: "neutral",
} as const;
const unfinished = (f: ReportFile) => f.status === "queued" || f.status === "preparing";

/** The files a person asked for in the last seven days. Only their own, and only for 24 hours each. */
export function FilesScreen({ files: first, words }: { files: ReportFile[]; words: Words }) {
  const f = useFormats();
  const [files, setFiles] = useState(first);
  const load = useCallback(() => {
    void myFiles()
      .then(setFiles)
      .catch(() => undefined);
  }, []);
  useSoftRefresh(load);
  const waiting = files.some(unfinished);
  useEffect(() => {
    if (!waiting) return;
    const timer = setInterval(load, 5_000);
    return () => clearInterval(timer);
  }, [waiting, load]);

  const open = async (file: ReportFile) => {
    const r = await keyedAnswer(openFile, "FilesScreen.openFile")({ id: file.id, name: file.name });
    if (r.ok) window.location.assign(r.data.url);
    else {
      toast.error(errorText(r.error));
      load();
    }
  };

  const columns: ReportColumn<ReportFile>[] = [
    {
      key: "report",
      header: t("reports.files.report"),
      cell: (x) => fileTitle(x.key, x.name, words),
    },
    {
      key: "period",
      header: t("reports.files.period"),
      cell: (x) => periodText(x.from, x.to, f.day),
    },
    {
      key: "format",
      header: t("reports.files.format"),
      cell: (x) => t(`reports.download.${x.format}`),
    },
    { key: "asked", header: t("reports.files.asked"), cell: (x) => f.dateTime(x.asked_at) },
    {
      key: "rows",
      header: t("reports.files.rows"),
      numeric: true,
      cell: (x) => (x.rows === null ? "" : f.count(x.rows)),
    },
    {
      key: "state",
      header: t("reports.files.state"),
      cell: (x) => (
        <span className="rp-state">
          <Badge tone={TONES[x.status]}>{t(`reports.files.states.${x.status}`)}</Badge>
          {x.status === "ready" && x.expires_at ? (
            <span className="cr-muted rp-small">
              {t("reports.files.until", { time: f.dateTime(x.expires_at) })}
            </span>
          ) : null}
          {x.status === "failed" ? (
            <span className="cr-muted rp-small">{errorText(x.error)}</span>
          ) : null}
        </span>
      ),
    },
    {
      key: "open",
      header: t("reports.files.open"),
      cell: (x) =>
        x.status === "ready" ? (
          <ActionButton
            doneLabel={false}
            busyLabel={t("core.feel.loading")}
            onAction={() => open(x)}
          >
            {t("reports.files.open")}
          </ActionButton>
        ) : (
          ""
        ),
    },
  ];

  return (
    <div className="app-stack cr rp">
      <PageHeader title={t("reports.files.title")} breadcrumbs={[t("reports.title")]} />
      <BackToReports />
      <p className="cr-muted">{t("reports.files.intro")}</p>
      {files.length === 0 ? (
        <EmptyState>{t("reports.files.none")}</EmptyState>
      ) : (
        <ReportTable
          title={t("reports.files.title")}
          columns={columns}
          rows={files}
          rowKey={(x) => x.id}
          className="rp-table rp-table--more"
        />
      )}
    </div>
  );
}
