"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Button, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import {
  DATE_FORMATS,
  NUMBER_FORMATS,
  formatDate,
  formatNumber,
  type RegionCountry,
  type RegionState,
  type RegionalSettings,
} from "@/core/regional/formats";
import type { AdminErrorKey, AdminResult } from "../../admin-model";
import type { BranchDetail } from "../../server/admin-data";
import type { BranchFormatInput } from "../../server/admin-actions";
import { Errors } from "./Errors";
import { Field } from "./Field";
import "./admin.css";

type Key =
  | "countryCode"
  | "stateCode"
  | "phoneCountryCode"
  | "timeZone"
  | "timeFormat"
  | "dateFormat"
  | "numberFormat";

const SAMPLE = new Date(Date.UTC(2026, 11, 31, 14, 5));

/**
 * "This branch uses a different format" (standard 3.4). Off: the branch follows the company. On:
 * each field is either "Inherited from company (...)" (stored as nothing, so later company changes
 * flow through) or the branch's own value, with "Reset to company default".
 */
export function BranchFormatPanel({
  branchId,
  initial,
  company,
  countries,
  states,
  timeZones,
  mayEdit,
  save,
}: {
  branchId: string;
  initial: BranchDetail["format"];
  /** The company's own values (no branch). */
  company: RegionalSettings;
  countries: RegionCountry[];
  states: RegionState[];
  timeZones: string[];
  mayEdit: boolean;
  save: WithKey<(input: BranchFormatInput) => Promise<AdminResult<{ branch_id: string }>>>;
}) {
  const router = useRouter();
  const [on, setOn] = useState(initial.usesOwnFormat);
  const [v, setV] = useState<Record<Key, string>>({
    countryCode: initial.countryCode ?? "",
    stateCode: initial.stateCode ?? "",
    phoneCountryCode: initial.phoneCountryCode ?? "",
    timeZone: initial.timeZone ?? "",
    timeFormat: initial.timeFormat ?? "",
    dateFormat: initial.dateFormat ?? "",
    numberFormat: initial.numberFormat ?? "",
  });
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);

  const countryLabel = (code: string) => countries.find((c) => c.code === code)?.name ?? code;
  const country = v.countryCode || company.countryCode;
  const countryStates = states.filter((s) => s.countryCode === country);
  const stateLabel = (code: string | null) =>
    code
      ? (states.find((s) => s.code === code)?.name ?? code)
      : t("access.admin.branchFormat.noState");
  const sampleDate = (f: string) =>
    formatDate(SAMPLE, { timeZone: "UTC", dateFormat: f as RegionalSettings["dateFormat"] });
  const sampleNumber = (f: string) =>
    formatNumber(1234567.89, { numberFormat: f as RegionalSettings["numberFormat"] });

  // What the company has, as shown in "Inherited from company (...)".
  const companyShown: Record<Key, string> = {
    countryCode: countryLabel(company.countryCode),
    stateCode: stateLabel(company.stateCode),
    phoneCountryCode: company.phoneCountryCode,
    timeZone: company.timeZone,
    timeFormat: t(`access.admin.company.timeFormats.${company.timeFormat}`),
    dateFormat: `${company.dateFormat} · ${sampleDate(company.dateFormat)}`,
    numberFormat: sampleNumber(company.numberFormat),
  };

  const options: Record<Key, Array<{ value: string; label: string }>> = {
    countryCode: countries.map((c) => ({ value: c.code, label: c.name })),
    stateCode: countryStates.map((s) => ({ value: s.code, label: s.name })),
    phoneCountryCode: [...new Set(countries.map((c) => c.phoneCode))]
      .sort((a, b) => Number(a.slice(1)) - Number(b.slice(1)))
      .map((p) => ({ value: p, label: p })),
    timeZone: timeZones.map((z) => ({ value: z, label: z })),
    timeFormat: ["12h", "24h"].map((f) => ({
      value: f,
      label: t(`access.admin.company.timeFormats.${f}`),
    })),
    dateFormat: DATE_FORMATS.map((f) => ({ value: f, label: `${f} · ${sampleDate(f)}` })),
    numberFormat: NUMBER_FORMATS.map((f) => ({ value: f, label: sampleNumber(f) })),
  };

  const labels: Record<Key, string> = {
    countryCode: t("access.admin.branchFormat.country"),
    stateCode: t("access.admin.branchFormat.state"),
    phoneCountryCode: t("access.admin.branchFormat.phoneCode"),
    timeZone: t("access.admin.branchFormat.timeZone"),
    timeFormat: t("access.admin.branchFormat.timeFormat"),
    dateFormat: t("access.admin.branchFormat.dateFormat"),
    numberFormat: t("access.admin.branchFormat.numberFormat"),
  };

  const set = (k: Key, value: string) => {
    setSaved(false);
    // A new country takes no company state with it.
    setV((cur) =>
      k === "countryCode" ? { ...cur, countryCode: value, stateCode: "" } : { ...cur, [k]: value },
    );
  };

  const submit = async () => {
    setBusy(true);
    setErrors([]);
    setSaved(false);
    const r = await keyed(save)({ branchId, usesOwnFormat: on, ...v });
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    setSaved(true);
    router.refresh();
  };

  const field = (k: Key) => {
    // The state list belongs to the country: a branch in another country with no list here has none.
    if (k === "stateCode" && v.countryCode && countryStates.length === 0) return null;
    const inherited = v[k] === "";
    return (
      <Field
        key={k}
        label={labels[k]}
        hint={
          inherited
            ? t("access.admin.branchFormat.inherited", {
                value: k === "stateCode" && v.countryCode ? stateLabel(null) : companyShown[k],
              })
            : t("access.admin.branchFormat.own")
        }
      >
        <Select
          value={v[k]}
          disabled={!mayEdit}
          onChange={(e) => set(k, e.target.value)}
          options={[
            {
              value: "",
              label: t("access.admin.branchFormat.inherited", {
                value: k === "stateCode" && v.countryCode ? stateLabel(null) : companyShown[k],
              }),
            },
            ...options[k],
          ]}
        />
      </Field>
    );
  };

  const keys: Key[] = [
    "countryCode",
    "stateCode",
    "phoneCountryCode",
    "timeZone",
    "timeFormat",
    "dateFormat",
    "numberFormat",
  ];

  return (
    <section className="adm-panel" aria-labelledby="branch-format-title">
      <h2 className="adm-panel__title" id="branch-format-title">
        {t("access.admin.branchFormat.title")}
      </h2>
      {!mayEdit ? <p className="adm-muted">{t("access.admin.branchFormat.notAllowed")}</p> : null}
      <Toggle
        checked={on}
        disabled={!mayEdit}
        onChange={(next) => {
          setOn(next);
          setSaved(false);
        }}
        label={t("access.admin.branchFormat.toggle")}
        hint={t("access.admin.branchFormat.toggleHint")}
      />
      {on ? (
        <>
          <div className="adm-grid">{keys.map(field)}</div>
          {mayEdit && keys.some((k) => v[k] !== "") ? (
            <div className="adm-buttons">
              <Button
                variant="secondary"
                type="button"
                onClick={() => {
                  setSaved(false);
                  setV(Object.fromEntries(keys.map((k) => [k, ""])) as Record<Key, string>);
                }}
              >
                {t("access.admin.branchFormat.reset")}
              </Button>
            </div>
          ) : null}
          <p className="adm-muted">{t("access.admin.branchFormat.zoneNote")}</p>
        </>
      ) : null}
      <Errors errors={errors} />
      {saved ? (
        <p className="adm-note" role="status">
          {t("access.admin.saved")}
        </p>
      ) : null}
      {mayEdit ? (
        <div className="adm-buttons">
          <ActionButton
            doneLabel={false}
            variant="primary"
            type="button"
            disabled={busy}
            onAction={() => submit()}
          >
            {t("access.admin.branchFormat.save")}
          </ActionButton>
        </div>
      ) : null}
    </section>
  );
}
