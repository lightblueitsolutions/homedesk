"use client";

import { useAddressSetup } from "@/core/address/AddressSetup";
import Link from "next/link";
import { useEffect, useState } from "react";
import { ActionButton, Button, Card, PageHeader, Select, StatTile } from "@/core/ui";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { errorText, importMessage } from "./format";
import {
  IMPORT_FIELDS,
  MAX_IMPORT_ROWS,
  buildErrorCsv,
  guessMapping,
  missingRequired,
  parseCsv,
  precheckRow,
  toImportRows,
  type ColumnMapping,
  type ImportError,
  type ImportField,
} from "../lib/csv";
import type { BranchOption, ImportResult } from "../types";
import { loadPhoneRules } from "@/core/phone";
import { normalisePhone } from "../lib/phone";

type Step = "upload" | "map" | "preview" | "done";

/** CSV import (Phase 1 section 6.4): upload, map columns, preview, import, error file. */
export function ImportScreen() {
  const { repo, viewer } = useCustomers();
  const t = useLabelled();
  const [step, setStep] = useState<Step>("upload");
  const [fileName, setFileName] = useState("");
  const [header, setHeader] = useState<string[]>([]);
  const [data, setData] = useState<string[][]>([]);
  const [mapping, setMapping] = useState<ColumnMapping | null>(null);
  const [result, setResult] = useState<ImportResult | null>(null);
  const [errors, setErrors] = useState<ImportError[]>([]);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  // New customers belong to a branch, so they show when the list is filtered by it (DL-5417).
  const [branches, setBranches] = useState<BranchOption[] | null>(null);
  // Kept apart from the other problems: choosing a file must not hide why Preview is off.
  const [branchesFailed, setBranchesFailed] = useState(false);
  const [branchId, setBranchId] = useState("");

  useEffect(() => {
    repo
      .branches()
      .then((b) => {
        setBranches(b);
        // One branch: nothing to choose. More: the person says which.
        if (b.length === 1) setBranchId(b[0]!.id);
      })
      .catch(() => setBranchesFailed(true));
  }, [repo]);

  // The company country's postal code rule (standard 12.5), from the page's address setup.
  const setup = useAddressSetup();
  const postalPattern = setup.catalogue.countries.find(
    (c) => c.code === setup.defaults.countryCode,
  )?.postalPattern;

  if (!viewer.permissions.import)
    return <p className="app-empty">{t("customers.errors.notAllowed")}</p>;

  const readFile = async (f: File) => {
    setProblem(null);
    // Every row is checked against the number plan of its country, so the plans come first.
    if (!(await loadPhoneRules())) return setProblem(t("core.errors.noAnswerRead"));
    const rows = parseCsv(await f.text());
    if (rows.length < 2) return setProblem(t("customers.import.emptyFile"));
    if (rows.length - 1 > MAX_IMPORT_ROWS)
      return setProblem(t("customers.import.tooMany", { max: "5,000" }));
    setFileName(f.name);
    setHeader(rows[0]!);
    setData(rows.slice(1));
    setMapping(guessMapping(rows[0]!));
    setStep("map");
  };

  const run = async (dryRun: boolean) => {
    if (!mapping) return;
    setBusy(true);
    setProblem(null);
    try {
      const rows = toImportRows(data, mapping);
      const local: ImportError[] = [];
      // The server gets the number exactly as checked here, as a +country number (DL-2649), so a
      // cell that already carries its country code is never given a second one.
      const good = rows
        .filter((r) => {
          const p = precheckRow(r, viewer.countryCode, postalPattern);
          if (p) local.push({ line: r.line, message: p });
          return !p;
        })
        .map((r) => ({ ...r, mobile: normalisePhone(r.mobile, viewer.countryCode) ?? r.mobile }));
      const r = await repo.importRows(good, dryRun, branchId || null);
      setResult(r);
      setErrors([...local, ...r.errors].sort((a, b) => a.line - b.line));
      setStep(dryRun ? "preview" : "done");
    } catch (e) {
      setProblem(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  const downloadErrors = () => {
    const csv = buildErrorCsv(
      header,
      data,
      errors.map((e) => ({ ...e, message: importMessage(e.message) })),
      t("customers.import.problemColumn"),
    );
    const url = URL.createObjectURL(new Blob([csv], { type: "text/csv;charset=utf-8" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = `${fileName.replace(/\.csv$/i, "") || "import"}-errors.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };

  // Until the branches are read nothing is imported: the customers would have none.
  const needsBranch = !branches || (branches.length > 1 && !branchId);
  const missing = mapping ? missingRequired(mapping) : [];

  return (
    <div className="cust-page">
      <PageHeader title={t("customers.import.title")} breadcrumbs={[t("customers.list.title")]} />
      {branchesFailed ? (
        <p className="cust-error" role="alert">
          {t("customers.import.branchesFailed")}
        </p>
      ) : null}
      {problem ? (
        <p className="cust-error" role="alert">
          {problem}
        </p>
      ) : null}

      {step === "upload" ? (
        <Card title={t("customers.import.uploadTitle")}>
          <p className="cust-muted">{t("customers.import.uploadHelp", { max: "5,000" })}</p>
          <Field label={t("customers.import.file")}>
            <input
              className="cust-file"
              type="file"
              accept=".csv,text/csv"
              onChange={(e) => {
                const f = e.target.files?.[0];
                if (f) void readFile(f);
              }}
            />
          </Field>
        </Card>
      ) : null}

      {step === "map" && mapping ? (
        <Card
          title={t("customers.import.mapTitle", { file: fileName, rows: data.length })}
          footer={
            <div className="cust-actions">
              <Button variant="ghost" onClick={() => setStep("upload")}>
                {t("customers.common.back")}
              </Button>
              <ActionButton
                busy={busy}
                busyLabel={t("customers.import.checking")}
                doneLabel={false}
                variant="primary"
                disabled={missing.length > 0 || needsBranch}
                onAction={() => run(true)}
              >
                {t("customers.import.preview")}
              </ActionButton>
            </div>
          }
        >
          <div className="cust-form-grid">
            {branches && branches.length > 1 ? (
              <Field label={t("customers.import.branch")} required>
                <Select
                  value={branchId}
                  onChange={(e) => setBranchId(e.target.value)}
                  options={[
                    { value: "", label: t("customers.import.chooseBranch") },
                    ...branches.map((b) => ({ value: b.id, label: b.name })),
                  ]}
                />
              </Field>
            ) : null}
            {IMPORT_FIELDS.map((f: ImportField) => (
              <Field
                key={f}
                label={t(`customers.import.fields.${f}`)}
                required={f === "mobile" || f === "name"}
              >
                <Select
                  value={String(mapping[f])}
                  onChange={(e) => setMapping({ ...mapping, [f]: Number(e.target.value) })}
                  options={[
                    { value: "-1", label: t("customers.import.notInFile") },
                    ...header.map((h, i) => ({
                      value: String(i),
                      label: h || t("customers.import.column", { n: i + 1 }),
                    })),
                  ]}
                />
              </Field>
            ))}
          </div>
          {missing.length ? (
            <p className="cust-error">{t("customers.import.needMobileAndName")}</p>
          ) : null}
          <p className="cust-muted">{t("customers.import.flagsHelp")}</p>
        </Card>
      ) : null}

      {(step === "preview" || step === "done") && result ? (
        <Card
          title={
            step === "preview"
              ? t("customers.import.previewTitle")
              : t("customers.import.doneTitle")
          }
          footer={
            <div className="cust-actions">
              {errors.length ? (
                <Button variant="secondary" onClick={downloadErrors}>
                  {t("customers.import.downloadErrors")}
                </Button>
              ) : null}
              {step === "preview" ? (
                <>
                  <Button variant="ghost" onClick={() => setStep("map")}>
                    {t("customers.common.back")}
                  </Button>
                  <ActionButton
                    busy={busy}
                    busyLabel={t("customers.import.importing")}
                    doneLabel={false}
                    variant="primary"
                    disabled={result.new + result.updated === 0}
                    onAction={() => run(false)}
                  >
                    {t("customers.import.import")}
                  </ActionButton>
                </>
              ) : (
                <Link href="/customers">{t("customers.import.backToList")}</Link>
              )}
            </div>
          }
        >
          <div className="cust-stats">
            <StatTile label={t("customers.import.new")} value={result.new} />
            <StatTile label={t("customers.import.update")} value={result.updated} />
            <StatTile label={t("customers.import.errors")} value={errors.length} />
          </div>
          {errors.length ? (
            <ul className="cust-list">
              {errors.slice(0, 20).map((e) => (
                <li key={`${e.line}-${e.message}`} className="cust-list__item">
                  <span>{t("customers.import.line", { n: e.line })}</span>
                  <span className="cust-muted">{importMessage(e.message)}</span>
                </li>
              ))}
              {errors.length > 20 ? (
                <li className="cust-muted">
                  {t("customers.import.moreErrors", { n: errors.length - 20 })}
                </li>
              ) : null}
            </ul>
          ) : null}
          <p className="cust-muted">{t("customers.import.neverOverwrite")}</p>
        </Card>
      ) : null}
    </div>
  );
}
