"use client";

import { useMemo, useState } from "react";
import { t } from "@/core/i18n";
import { ActionButton, Card, Field, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { uploadFileKinds, type Stage, type UploadRule, type Workspace } from "../types";
import { sortStages } from "../validation";
import { saveError, useRows } from "./useRows";
import { useSettingsRepository } from "./SettingsProvider";
import { Still } from "@/core/ui/may-change";
import { WorkspacePicker } from "./WorkspacePicker";
import "./settings.css";

const MAX_FILE_CHOICES = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
/** 1 MB up to the platform ceiling (the private file store's own limit, DL-409). */
const MAX_MB_CHOICES = [1, 2, 3, 4, 5];

/**
 * Order uploads of one workspace (Ibrahim, 23 Nov 2026; DL-400): a photo or file on one-off
 * orders and on recurring orders, each switched on separately, optional or mandatory, and the
 * stage a mandatory upload is needed before (Completed unless the company picks another).
 */
export function UploadRulesScreen({ recurring = false }: { recurring?: boolean }) {
  const workspaces = useRows<Workspace>("workspaces");
  const [picked, setPicked] = useState("");
  const active = useMemo(() => workspaces.rows.filter((w) => w.is_active), [workspaces.rows]);
  const workspaceId = picked || active[0]?.id || "";
  const filter = { workspace_id: workspaceId || "none" };
  const rules = useRows<UploadRule>("workspace_upload_rules", filter);
  const stages = useRows<Stage>("workspace_stages", filter);
  const choices = useMemo(
    () =>
      sortStages(stages.rows).filter(
        (s) => !s.is_hidden && !["new", "cancelled", "completed"].includes(s.tag),
      ),
    [stages.rows],
  );
  const [problem, setProblem] = useState<string | null>(null);
  const error = workspaces.error ?? rules.error ?? stages.error;
  const ordered = (["one_off", "recurring"] as const)
    .filter((k) => k !== "recurring" || recurring)
    .map((k) => rules.rows.find((r) => r.order_kind === k))
    .filter((r): r is UploadRule => Boolean(r));

  return (
    <div className="settings-page">
      <PageHeader title={t("settings.uploads.title")} breadcrumbs={[t("settings.breadcrumb")]} />
      <p className="settings-note">{t("settings.uploads.intro")}</p>
      {active.length ? (
        <WorkspacePicker workspaces={active} value={workspaceId} onChange={setPicked} />
      ) : null}
      {error || problem ? (
        <p role="alert" className="settings-error">
          {error ?? problem}
        </p>
      ) : null}
      {rules.loading ? <p className="settings-note">{t("settings.common.loading")}</p> : null}
      <Still>
        <div className="settings-upload-grid">
          {ordered.map((r) => (
            <RuleCard
              key={`${r.id}-${r.instruction ?? ""}`}
              rule={r}
              stages={choices}
              onProblem={setProblem}
              onSaved={() => void rules.reload()}
            />
          ))}
        </div>
      </Still>
    </div>
  );
}

function RuleCard({
  rule,
  stages,
  onProblem,
  onSaved,
}: {
  rule: UploadRule;
  stages: Stage[];
  onProblem: (p: string | null) => void;
  onSaved: () => void;
}) {
  const repo = useSettingsRepository();
  const [instruction, setInstruction] = useState(rule.instruction ?? "");
  const kind = t(`settings.uploads.kind.${rule.order_kind}`);
  const save = async (patch: Partial<UploadRule>) => {
    try {
      await repo.update("workspace_upload_rules", rule.id, patch);
      onProblem(null);
      onSaved();
    } catch (e) {
      onProblem(saveError(e));
    }
  };
  const trimmed = instruction.trim();
  const instructionOk = trimmed === "" || (trimmed.length >= 2 && trimmed.length <= 120);

  return (
    <Card>
      <div className="settings-form" data-testid={`upload-rule-${rule.order_kind}`}>
        <h2 className="settings-upload-title">{kind}</h2>
        <Toggle
          checked={rule.is_on}
          label={t("settings.uploads.isOn")}
          hint={t(`settings.uploads.isOnHint.${rule.order_kind}`)}
          onChange={(n) => void save({ is_on: n })}
        />
        {rule.is_on ? (
          <>
            <Toggle
              checked={rule.is_mandatory}
              label={t("settings.uploads.mandatory")}
              hint={t("settings.uploads.mandatoryHint")}
              onChange={(n) => void save({ is_mandatory: n })}
            />
            {rule.is_mandatory ? (
              <Field id={`ur-stage-${rule.id}`} label={t("settings.uploads.before")}>
                <Select
                  id={`ur-stage-${rule.id}`}
                  value={rule.required_before_stage_id ?? ""}
                  onChange={(e) => void save({ required_before_stage_id: e.target.value || null })}
                  options={[
                    { value: "", label: t("settings.uploads.beforeCompleted") },
                    ...stages.map((s) => ({ value: s.id, label: s.name })),
                  ]}
                />
              </Field>
            ) : null}
            <Field id={`ur-kind-${rule.id}`} label={t("settings.uploads.fileKind")}>
              <Select
                id={`ur-kind-${rule.id}`}
                value={rule.file_kind}
                onChange={(e) =>
                  void save({ file_kind: e.target.value as UploadRule["file_kind"] })
                }
                options={uploadFileKinds.map((k) => ({
                  value: k,
                  label: t(`settings.uploads.fileKinds.${k}`),
                }))}
              />
            </Field>
            <Field id={`ur-max-${rule.id}`} label={t("settings.uploads.maxFiles")}>
              <Select
                id={`ur-max-${rule.id}`}
                value={String(rule.max_files)}
                onChange={(e) => void save({ max_files: Number(e.target.value) })}
                options={MAX_FILE_CHOICES.map((n) => ({ value: String(n), label: String(n) }))}
              />
            </Field>
            <Field
              id={`ur-mb-${rule.id}`}
              label={t("settings.uploads.maxFileMb")}
              hint={t("settings.uploads.maxFileMbHint")}
            >
              <Select
                id={`ur-mb-${rule.id}`}
                value={String(rule.max_file_mb)}
                onChange={(e) => void save({ max_file_mb: Number(e.target.value) })}
                options={MAX_MB_CHOICES.map((n) => ({
                  value: String(n),
                  label: t("settings.uploads.mb", { n }),
                }))}
              />
            </Field>
            <Field
              id={`ur-text-${rule.id}`}
              label={t("settings.uploads.instruction")}
              hint={t("settings.uploads.instructionHint")}
            >
              <Input
                id={`ur-text-${rule.id}`}
                value={instruction}
                maxLength={120}
                onChange={(e) => setInstruction(e.target.value)}
              />
            </Field>
            <div className="settings-actions">
              <ActionButton
                doneLabel={false}
                variant="secondary"
                disabled={!instructionOk || trimmed === (rule.instruction ?? "")}
                onAction={() => save({ instruction: trimmed || null })}
              >
                {t("settings.uploads.saveInstruction")}
              </ActionButton>
            </div>
          </>
        ) : null}
      </div>
    </Card>
  );
}
