"use client";
import { readOrSay } from "@/core/ui/no-connection";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import {
  ActionButton,
  Button,
  Card,
  Input,
  PageHeader,
  Select,
  StatTile,
  ToggleList,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { loadPhoneRules } from "@/core/phone";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import {
  LEAD_FIELDS,
  buildLeadErrorCsv,
  chunkLeadRows,
  guessLeadMapping,
  importInParts,
  mergeLeadRows,
  previewCounts,
  readSheet,
  toLeadRows,
  type LeadField,
  type LeadImportRow,
  type LeadMapping,
} from "../lib/sheet";
import {
  LEAD_SOURCES,
  MAX_IMPORT_ROWS,
  type ImportOutcome,
  type LeadsErrorKey,
  type LeadsResult,
  type LeadSource,
  type Option,
} from "../model";
import { LeadsErrors } from "./LeadsErrors";

export interface ImportInput {
  branchId: string;
  ownerIds: string[];
  source: LeadSource;
  campaignName: string | null;
  fileName: string;
  workspaceId: string | null;
  rows: LeadImportRow[];
  /** Later parts of one file: the first part's batch and the leads made so far (DL-611). */
  batchId?: string | null;
  rrOffset?: number;
}

/** Files above this size are refused before reading (the reader holds the file in memory). */
const MAX_FILE_MB = 10;

type Step = "upload" | "map" | "done";

/**
 * Lead import (section 4.1, OW and BM): upload a CSV or Excel file, match its columns, see what will
 * happen, choose who calls the leads (round-robin across the chosen staff), import, and download
 * the rows that were not imported. Section 4.5 rules: up to 5,000 rows, duplicate mobiles in the
 * file merged, mobiles already open as leads skipped and listed.
 */
export function LeadImportScreen({
  staffId,
  branches,
  workspaces,
  countryCode,
  ownersFor,
  submit,
}: {
  /** The importer: chosen to call the leads by default when they work leads in the branch. */
  staffId: string;
  branches: Option[];
  workspaces: Option[];
  countryCode: string;
  ownersFor: (branchId: string) => Promise<Option[]>;
  submit: WithKey<(input: ImportInput) => Promise<LeadsResult<ImportOutcome>>>;
}) {
  const formats = useFormats();
  const [step, setStep] = useState<Step>("upload");
  const [fileName, setFileName] = useState("");
  const [header, setHeader] = useState<string[]>([]);
  const [data, setData] = useState<string[][]>([]);
  const [mapping, setMapping] = useState<LeadMapping | null>(null);
  const [branchId, setBranchId] = useState(branches[0]?.id ?? "");
  const [owners, setOwners] = useState<Option[]>([]);
  const [chosen, setChosen] = useState<string[]>([]);
  const [source, setSource] = useState<LeadSource>("import");
  const [campaign, setCampaign] = useState("");
  const [workspaceId, setWorkspaceId] = useState("");
  const [problem, setProblem] = useState<string | null>(null);
  const [errors, setErrors] = useState<LeadsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState<ImportOutcome | null>(null);
  const [sent, setSent] = useState(0);
  const [sendTotal, setSendTotal] = useState(0);
  // A file picked while the screen was still loading (before its buttons came alive) is read as
  // soon as the screen is ready, instead of being lost (DL-2830: screens now show before they load).
  const earlyFileRead = useRef(false);

  useEffect(() => {
    if (!branchId) return;
    let live = true;
    void readOrSay(ownersFor(branchId)).then((o) => {
      if (!live || !o) return;
      setOwners(o);
      setChosen((c) => {
        const kept = c.filter((id) => o.some((x) => x.id === id));
        // Section 4.5: the importer by default, when they are one of the people who work leads here.
        return kept.length || !o.some((x) => x.id === staffId) ? kept : [staffId];
      });
    });
    return () => {
      live = false;
    };
  }, [branchId, ownersFor, staffId]);

  const readFile = async (f: File) => {
    setProblem(null);
    if (f.size > MAX_FILE_MB * 1024 * 1024)
      return setProblem(t("leads.import.tooLarge", { max: String(MAX_FILE_MB) }));
    // Every row is checked against the number plan of its country, so the plans come first.
    if (!(await loadPhoneRules())) return setProblem(t("core.errors.noAnswerRead"));
    let rows: string[][];
    try {
      rows = await readSheet(f);
    } catch {
      return setProblem(t("leads.import.unreadable"));
    }
    if (rows.length < 2) return setProblem(t("leads.import.emptyFile"));
    if (rows.length - 1 > MAX_IMPORT_ROWS)
      return setProblem(t("leads.import.tooMany", { max: "5,000" }));
    setFileName(f.name);
    setHeader(rows[0]!);
    setData(rows.slice(1));
    setMapping(guessLeadMapping(rows[0]!));
    setResult(null);
    setStep("map");
  };

  const rows = mapping ? toLeadRows(data, mapping) : [];
  const counts = previewCounts(rows, countryCode);

  const run = async () => {
    if (!mapping) return;
    setBusy(true);
    setErrors([]);
    setProblem(null);
    setSent(0);
    // A file goes in parts of up to 1,000 rows (each request stays well under the server's 1 MB
    // limit, DL-611); rows with the same mobile are merged across the whole file first.
    const merged = mergeLeadRows(rows, countryCode);
    const parts = chunkLeadRows(merged.rows);
    setSendTotal(merged.rows.length);
    const out = await importInParts(
      parts,
      (part, batchId, rrOffset) =>
        keyedAnswer(
          submit,
          "LeadImportScreen.submit",
        )({
          branchId,
          ownerIds: chosen,
          source,
          campaignName: campaign.trim() || null,
          fileName,
          workspaceId: workspaceId || null,
          rows: part,
          batchId,
          rrOffset,
        }),
      setSent,
    );
    setBusy(false);
    if (out.failed) {
      if (out.errors && !out.total) return setErrors(out.errors);
      if (out.errors) setErrors(out.errors);
      setProblem(
        t("leads.import.partFailed", {
          done: formats.count(out.sentRows),
          total: formats.count(merged.rows.length),
        }),
      );
      if (!out.total) return;
    }
    if (!out.total) return;
    setResult({ ...out.total, merged: out.total.merged + merged.merged });
    setStep("done");
  };

  const notImported = result
    ? [
        ...result.invalid.map((i) => ({
          row: i.row,
          message: t(`leads.import.problems.${i.problem}`),
        })),
        ...result.skipped.map((s) => ({
          row: s.row,
          message: t("leads.import.problems.already_lead"),
        })),
      ]
    : [];

  const downloadErrors = () => {
    const csv = buildLeadErrorCsv(header, data, notImported, t("leads.import.problemColumn"));
    const url = URL.createObjectURL(new Blob([csv], { type: "text/csv;charset=utf-8" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = `${fileName.replace(/\.(csv|xlsx)$/i, "") || "leads"}-not-imported.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };

  return (
    <div className="leads">
      <PageHeader title={t("leads.import.title")} breadcrumbs={[t("leads.all.title")]} />
      {problem ? (
        <p className="leads-error" role="alert">
          {problem}
        </p>
      ) : null}

      {step === "upload" ? (
        <Card title={t("leads.import.uploadTitle")}>
          <p className="leads-muted">{t("leads.import.uploadHelp", { max: "5,000" })}</p>
          <Field label={t("leads.import.file")}>
            <input
              className="leads-file"
              type="file"
              accept=".csv,.xlsx,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
              ref={(el) => {
                const f = el?.files?.[0];
                if (f && !earlyFileRead.current) {
                  earlyFileRead.current = true;
                  void readFile(f);
                }
              }}
              onChange={(e) => {
                earlyFileRead.current = true;
                const f = e.target.files?.[0];
                if (f) void readFile(f);
              }}
            />
          </Field>
        </Card>
      ) : null}

      {step === "map" && mapping ? (
        <>
          <Card title={t("leads.import.mapTitle", { file: fileName, rows: data.length })}>
            <div className="leads-form">
              {LEAD_FIELDS.map((f: LeadField) => (
                <Field key={f} label={t(`leads.import.fields.${f}`)} required={f === "mobile"}>
                  <Select
                    value={String(mapping[f])}
                    onChange={(e) => setMapping({ ...mapping, [f]: Number(e.target.value) })}
                    options={[
                      { value: "-1", label: t("leads.import.notInFile") },
                      ...header.map((h, i) => ({
                        value: String(i),
                        label: h || t("leads.import.column", { n: i + 1 }),
                      })),
                    ]}
                  />
                </Field>
              ))}
            </div>
            {mapping.mobile < 0 ? (
              <p className="leads-error">{t("leads.import.needMobile")}</p>
            ) : null}
          </Card>

          <Card title={t("leads.import.detailsTitle")}>
            <div className="leads-form">
              {branches.length > 1 ? (
                <Field label={t("leads.fields.branch")} required>
                  <Select
                    value={branchId}
                    onChange={(e) => setBranchId(e.target.value)}
                    options={branches.map((b) => ({ value: b.id, label: b.name }))}
                  />
                </Field>
              ) : null}
              <Field label={t("leads.fields.source")} required>
                <Select
                  value={source}
                  onChange={(e) => setSource(e.target.value as LeadSource)}
                  options={LEAD_SOURCES.map((s) => ({ value: s, label: t(`leads.sources.${s}`) }))}
                />
              </Field>
              <Field
                label={t("leads.fields.campaign")}
                hint={t("leads.import.campaignHint", { file: fileName })}
              >
                <Input
                  value={campaign}
                  maxLength={120}
                  onChange={(e) => setCampaign(e.target.value)}
                />
              </Field>
              <Field label={t("leads.fields.workspace")}>
                <Select
                  value={workspaceId}
                  onChange={(e) => setWorkspaceId(e.target.value)}
                  options={[
                    { value: "", label: t("leads.fields.noWorkspace") },
                    ...workspaces.map((w) => ({ value: w.id, label: w.name })),
                  ]}
                />
              </Field>
            </div>
            <h3 className="leads-h3">{t("leads.import.whoCalls")}</h3>
            <p className="leads-muted">{t("leads.import.roundRobin")}</p>
            {owners.length ? (
              <ToggleList
                items={owners.map((o) => ({
                  id: o.id,
                  label: o.name,
                  checked: chosen.includes(o.id),
                }))}
                onChange={(id, on) =>
                  setChosen((c) => (on ? [...c, id] : c.filter((x) => x !== id)))
                }
                onSetAll={(on) => setChosen(on ? owners.map((o) => o.id) : [])}
              />
            ) : (
              <p className="leads-muted">{t("leads.import.noOwners")}</p>
            )}
          </Card>

          <Card title={t("leads.import.previewTitle")}>
            <div className="leads-stats">
              <StatTile label={t("leads.import.rows")} value={counts.rows} />
              <StatTile label={t("leads.import.willBeLeads")} value={counts.leads} />
              <StatTile label={t("leads.import.mergedCount")} value={counts.merged} />
              <StatTile label={t("leads.import.problemCount")} value={counts.invalid.length} />
            </div>
            <p className="leads-muted">{t("leads.import.skipHelp")}</p>
            <LeadsErrors errors={errors} />
            <div className="leads-actions">
              <Button variant="ghost" onClick={() => setStep("upload")}>
                {t("leads.common.back")}
              </Button>
              <ActionButton
                variant="primary"
                busy={busy}
                disabled={mapping.mobile < 0 || !chosen.length || counts.leads === 0}
                onAction={run}
                busyLabel={
                  sent
                    ? t("leads.import.progress", {
                        done: formats.count(sent),
                        total: formats.count(sendTotal),
                      })
                    : t("leads.import.importing")
                }
                doneLabel={false}
              >
                {t("leads.import.import", { n: counts.leads })}
              </ActionButton>
            </div>
          </Card>
        </>
      ) : null}

      {step === "done" && result ? (
        <Card title={t("leads.import.doneTitle")}>
          <div className="leads-stats">
            <StatTile label={t("leads.import.created")} value={result.created} />
            <StatTile label={t("leads.import.mergedCount")} value={result.merged} />
            <StatTile
              label={t("leads.import.skipped")}
              value={result.skipped.length + result.skipped_at_same_time}
            />
            <StatTile label={t("leads.import.problemCount")} value={result.invalid.length} />
          </div>
          {notImported.length ? (
            <ul className="leads-problems">
              {[...notImported]
                .sort((a, b) => a.row - b.row)
                .slice(0, 20)
                .map((e) => (
                  <li key={`${e.row}-${e.message}`}>
                    <span>{t("leads.import.line", { n: e.row })}</span>
                    <span className="leads-muted">{e.message}</span>
                  </li>
                ))}
              {notImported.length > 20 ? (
                <li className="leads-muted">
                  {t("leads.import.moreProblems", { n: notImported.length - 20 })}
                </li>
              ) : null}
            </ul>
          ) : null}
          <div className="leads-actions">
            {notImported.length ? (
              <Button variant="secondary" onClick={downloadErrors}>
                {t("leads.import.downloadErrors")}
              </Button>
            ) : null}
            <Link className="leads-button-link hd-focusable" href="/leads/all">
              {t("leads.import.toAll")}
            </Link>
          </div>
        </Card>
      ) : null}
    </div>
  );
}
