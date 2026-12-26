"use client";

import { t } from "@/core/i18n";
import { Input, Select } from "@/core/ui";
import { Field } from "@/modules/customers/components/Field";
import {
  ALL,
  PERIODS,
  placeChoices,
  type Named,
  type ReportFilters,
  type ReportOptions,
} from "../model";

type Offered = Pick<
  ReportOptions,
  "branches" | "can_compare" | "workspaces" | "staff" | "stages" | "modes" | "date_kind"
>;

/**
 * What to show: days, location, workspace, person, stage, payment mode. Only what the report knows
 * and the person may choose is offered (the database says so). Each choice carries the name it has
 * in the address, so the form also works before the page is ready.
 */
export function ReportFilterFields({
  options: o,
  value: f,
  onChange,
  sayAll = false,
}: {
  options: Offered;
  value: ReportFilters;
  onChange: (next: ReportFilters) => void;
  /** Say "all" in words, where a kept choice would win otherwise (a report of one's own). */
  sayAll?: boolean;
}) {
  const all = sayAll ? ALL : "";
  const places = placeChoices(o);
  const custom = !f.period;
  const list = (
    name: string,
    key: "workspace_ids" | "stage_ids" | "mode_ids",
    label: string,
    allLabel: string,
    choices: Named[] | null,
  ) =>
    choices && choices.length > 0 ? (
      <Field label={label}>
        <Select
          name={name}
          value={f[key]?.[0] ?? all}
          onChange={(e) => {
            const v = e.target.value;
            onChange({ ...f, [key]: v && v !== ALL ? [v] : sayAll ? [] : undefined });
          }}
          options={[
            { value: all, label: allLabel },
            ...choices.map((c) => ({ value: c.id, label: c.name })),
          ]}
        />
      </Field>
    ) : null;

  return (
    <>
      {o.date_kind === "day" ? (
        <Field label={t("reports.filters.day")}>
          <Input
            type="date"
            name="day"
            value={f.day ?? ""}
            onChange={(e) => onChange({ ...f, day: e.target.value || undefined })}
          />
        </Field>
      ) : null}
      {/* A list of this moment has no days, and keeps the chosen ones for the way back. */}
      {o.date_kind === "now"
        ? (["period", "from", "to"] as const).map((k) =>
            f[k] ? <input key={k} type="hidden" name={k} value={f[k]} /> : null,
          )
        : null}
      {o.date_kind === "range" ? (
        <>
          <Field label={t("reports.filters.period")}>
            <Select
              name="period"
              value={f.period ?? ""}
              onChange={(e) => {
                const period = e.target.value || undefined;
                onChange(
                  period
                    ? { ...f, period, from: undefined, to: undefined }
                    : { ...f, period: undefined },
                );
              }}
              options={[
                ...PERIODS.map((p) => ({ value: p, label: t(`reports.periods.${p}`) })),
                { value: "", label: t("reports.periods.custom") },
              ]}
            />
          </Field>
          {custom ? (
            <>
              <Field label={t("reports.filters.from")}>
                <Input
                  type="date"
                  name="from"
                  value={f.from ?? ""}
                  max={f.to}
                  onChange={(e) => onChange({ ...f, from: e.target.value || undefined })}
                />
              </Field>
              <Field label={t("reports.filters.to")}>
                <Input
                  type="date"
                  name="to"
                  value={f.to ?? ""}
                  min={f.from}
                  onChange={(e) => onChange({ ...f, to: e.target.value || undefined })}
                />
              </Field>
            </>
          ) : null}
        </>
      ) : null}
      {places.length > 1 ? (
        <Field label={t("reports.filters.branch")}>
          <Select
            name="b"
            value={f.branch_id ?? (f.type_label ? `type:${f.type_label}` : places[0]!.value)}
            onChange={(e) => {
              const v = e.target.value;
              onChange(
                v.startsWith("type:")
                  ? { ...f, branch_id: undefined, type_label: v.slice(5) }
                  : { ...f, branch_id: v, type_label: undefined },
              );
            }}
            options={places}
          />
        </Field>
      ) : null}
      {list(
        "w",
        "workspace_ids",
        t("reports.filters.workspace"),
        t("reports.filters.allWorkspaces"),
        o.workspaces,
      )}
      {list(
        "s",
        "stage_ids",
        t("reports.filters.stage"),
        t("reports.filters.allStages"),
        o.stages?.map((s) => ({ id: s.id, name: `${s.name} · ${s.workspace}` })) ?? null,
      )}
      {list("m", "mode_ids", t("reports.filters.mode"), t("reports.filters.allModes"), o.modes)}
      {o.staff && o.staff.length > 0 ? (
        <Field label={t("reports.filters.staff")}>
          <Select
            name="p"
            value={f.staff_id || all}
            onChange={(e) => {
              const v = e.target.value;
              onChange({ ...f, staff_id: v && v !== ALL ? v : sayAll ? "" : undefined });
            }}
            options={[
              { value: all, label: t("reports.filters.allStaff") },
              ...o.staff.map((s) => ({ value: s.id, label: s.name })),
            ]}
          />
        </Field>
      ) : null}
    </>
  );
}

/** True when the report has at least one thing to choose. */
export const hasFilters = (o: Offered): boolean =>
  o.date_kind !== "now" ||
  o.branches.length > 1 ||
  [o.workspaces, o.stages, o.modes, o.staff].some((l) => (l?.length ?? 0) > 0);
