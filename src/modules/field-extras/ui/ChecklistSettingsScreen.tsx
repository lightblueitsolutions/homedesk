"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type {
  ChecklistSetting,
  FieldExtrasErrorKey,
  FieldExtrasResult,
  WorkspaceStagesForChecklist,
} from "../model";
import "./field-extras.css";

export type SaveChecklistItem = (input: {
  id?: string;
  workspaceId: string;
  label: string;
  stageId: string;
  sortOrder: number;
  isActive: boolean;
}) => Promise<FieldExtrasResult<{ id: string }>>;

function Row({
  workspaceId,
  stages,
  item,
  nextOrder,
  save,
}: {
  workspaceId: string;
  stages: Array<{ id: string; name: string }>;
  item: ChecklistSetting | null;
  nextOrder: number;
  save: WithKey<SaveChecklistItem>;
}) {
  const router = useRouter();
  const [label, setLabel] = useState(item?.label ?? "");
  const [stageId, setStageId] = useState(item?.stageId ?? stages[stages.length - 1]?.id ?? "");
  const [active, setActive] = useState(item?.isActive ?? true);
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<FieldExtrasErrorKey[]>([]);
  const [done, setDone] = useState<string | null>(null);
  const dirty =
    !item || label !== item.label || stageId !== item.stageId || active !== item.isActive;

  const submit = async () => {
    setBusy(true);
    setErrors([]);
    setDone(null);
    const r = await keyed(
      save,
      "Row.save",
    )({
      id: item?.id,
      workspaceId,
      label,
      stageId,
      sortOrder: item?.sortOrder ?? nextOrder,
      isActive: active,
    }).catch(() => ({ ok: false as const, errors: ["failed" as const] }));
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setDone(item ? t("fieldExtras.checklist.saved") : t("fieldExtras.checklist.addedNew"));
    if (!item) setLabel("");
    router.refresh();
  };

  return (
    <li className="fx-item">
      <div className="fx-row">
        <div className="fx-grow">
          <Field
            label={t("fieldExtras.checklist.label")}
            hint={item ? undefined : t("fieldExtras.checklist.labelHint")}
          >
            <Input value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} />
          </Field>
        </div>
        <div className="fx-grow">
          <Field label={t("fieldExtras.checklist.stage")}>
            <Select
              value={stageId}
              onChange={(e) => setStageId(e.target.value)}
              options={stages.map((s) => ({ value: s.id, label: s.name }))}
            />
          </Field>
        </div>
      </div>
      <div className="fx-row">
        {item ? (
          <Toggle checked={active} onChange={setActive} label={t("fieldExtras.checklist.active")} />
        ) : null}
        <ActionButton
          done={Boolean(item && done)}
          variant={item ? "secondary" : "primary"}
          disabled={busy || !dirty || !label.trim() || !stageId}
          onAction={() => submit()}
        >
          {item ? t("fieldExtras.checklist.save") : t("fieldExtras.checklist.add")}
        </ActionButton>
        {/* An edit shows "Saved" on the button itself; a new item says it was added. */}
        {done && !item ? (
          <span className="fx-ok" role="status">
            {done}
          </span>
        ) : null}
      </div>
      {errors.length ? (
        <div className="fx-errors" role="alert">
          {errors.map((e) => (
            <p key={e}>{t(`fieldExtras.errors.${e}`)}</p>
          ))}
        </div>
      ) : null}
    </li>
  );
}

/**
 * The photo checklist (Phase 3 section 12): per workspace, the photos a job must have taken before
 * it reaches a stage ("Before" at In progress, "After" at Completed). Completed is blocked until
 * all are taken. An item is switched off, never deleted. The Owner (Manage settings) edits.
 */
export function ChecklistSettingsScreen({
  workspaces,
  items,
  save,
}: {
  workspaces: WorkspaceStagesForChecklist[];
  items: ChecklistSetting[];
  save: WithKey<SaveChecklistItem>;
}) {
  return (
    <div className="app-stack">
      <PageHeader title={t("fieldExtras.checklist.title")} />
      <p className="fx-muted">{t("fieldExtras.checklist.hint")}</p>
      {workspaces.length ? (
        workspaces.map((w) => {
          const mine = items.filter((i) => i.workspaceId === w.id);
          return (
            <section key={w.id} className="fx-panel" aria-labelledby={`fx-ws-${w.id}`}>
              <h2 id={`fx-ws-${w.id}`} className="fx-title">
                {w.name}
              </h2>
              {!mine.length ? <p className="fx-muted">{t("fieldExtras.checklist.none")}</p> : null}
              <ul className="fx-list">
                {mine.map((i) => (
                  <Row
                    key={`${i.id}:${i.label}:${i.stageId}:${i.isActive}`}
                    workspaceId={w.id}
                    stages={w.stages}
                    item={i}
                    nextOrder={mine.length}
                    save={save}
                  />
                ))}
                <Row
                  key={`new:${mine.length}`}
                  workspaceId={w.id}
                  stages={w.stages}
                  item={null}
                  nextOrder={mine.length}
                  save={save}
                />
              </ul>
            </section>
          );
        })
      ) : (
        <p className="fx-muted">{t("fieldExtras.checklist.noWorkspaces")}</p>
      )}
    </div>
  );
}
