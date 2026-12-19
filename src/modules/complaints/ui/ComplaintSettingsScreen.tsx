"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Card, Input, PageHeader, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  HOURS_RANGE,
  hoursOf,
  hoursProblems,
  type CategoryRow,
  type ComplaintErrorKey,
  type ComplaintsResult,
  type EscalationSettings,
} from "../model";
import { ComplaintsErrors } from "./ComplaintsErrors";
import "./complaints.css";

export interface SettingsActions {
  saveSettings: WithKey<(s: EscalationSettings) => Promise<ComplaintsResult<{ id: string }>>>;
  saveCategory: WithKey<
    (c: {
      id: string | null;
      label: string;
      isActive: boolean;
      sortOrder: number;
    }) => Promise<ComplaintsResult<{ id: string }>>
  >;
}

function CategoryItem({
  row,
  save,
}: {
  row: CategoryRow | null;
  save: SettingsActions["saveCategory"];
}) {
  const router = useRouter();
  const [label, setLabel] = useState(row?.label ?? "");
  const [active, setActive] = useState(row?.is_active ?? true);
  const [errors, setErrors] = useState<ComplaintErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const submit = async () => {
    setBusy(true);
    setSaved(false);
    setErrors([]);
    const r = await keyed(save)({
      id: row?.id ?? null,
      label,
      isActive: active,
      sortOrder: row?.sort_order ?? 0,
    });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setSaved(true);
    if (!row) setLabel("");
    router.refresh();
  };
  return (
    <li>
      <div className="cmp-row">
        <Field
          label={row ? t("complaints.settings.categoryName") : t("complaints.settings.newCategory")}
        >
          <Input value={label} maxLength={60} onChange={(e) => setLabel(e.target.value)} />
        </Field>
        {row ? (
          <Toggle
            checked={active}
            label={t("complaints.settings.categoryOn")}
            onChange={setActive}
          />
        ) : null}
        <ActionButton
          doneLabel={false}
          variant="secondary"
          disabled={busy || !label.trim()}
          onAction={() => submit()}
        >
          {row ? t("complaints.common.save") : t("complaints.settings.addCategory")}
        </ActionButton>
      </div>
      <ComplaintsErrors errors={errors} />
      {saved ? (
        <p className="cmp-muted" role="status">
          {t("complaints.common.saved")}
        </p>
      ) : null}
    </li>
  );
}

/**
 * Complaint settings (Phase 3 section 10): the hours before a complaint goes to the branch manager
 * and then to the Owner, the two redo visit switches (the Owner changes those; they decide money
 * rules), and the category list.
 */
export function ComplaintSettingsScreen({
  settings,
  categories,
  isOwner,
  actions,
}: {
  settings: EscalationSettings;
  categories: CategoryRow[];
  isOwner: boolean;
  actions: SettingsActions;
}) {
  const router = useRouter();
  const [bm, setBm] = useState(String(settings.toBmHours));
  const [ow, setOw] = useState(String(settings.toOwHours));
  const [incentive, setIncentive] = useState(settings.isRedoIncentive);
  const [invoice, setInvoice] = useState(settings.isRedoInvoiceNeeded);
  const [driver, setDriver] = useState(settings.isRedoDriverPay);
  const [errors, setErrors] = useState<ComplaintErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);

  const submit = async () => {
    setSaved(false);
    const next: EscalationSettings = {
      toBmHours: hoursOf(bm),
      toOwHours: hoursOf(ow),
      isRedoIncentive: incentive,
      isRedoInvoiceNeeded: invoice,
      isRedoDriverPay: driver,
    };
    const problems = hoursProblems(next.toBmHours, next.toOwHours);
    if (problems.length) return setErrors(problems);
    setBusy(true);
    setErrors([]);
    const r = await keyed(actions.saveSettings)(next);
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setSaved(true);
    router.refresh();
  };

  return (
    <div className="cmp">
      <PageHeader title={t("complaints.settings.title")} breadcrumbs={[t("settings.nav.group")]} />
      <p className="cmp-muted">{t("complaints.settings.hint")}</p>
      <Card title={t("complaints.settings.escalation")}>
        <form
          className="cmp-detail"
          onSubmit={(e) => {
            e.preventDefault();
            void submit();
          }}
        >
          <div className="cmp-form">
            <Field
              label={t("complaints.settings.toManager")}
              hint={t("complaints.settings.hoursHint", {
                min: HOURS_RANGE[0],
                max: HOURS_RANGE[1],
              })}
            >
              <Input inputMode="numeric" value={bm} onChange={(e) => setBm(e.target.value)} />
            </Field>
            <Field
              label={t("complaints.settings.toOwner")}
              hint={t("complaints.settings.hoursHint", {
                min: HOURS_RANGE[0],
                max: HOURS_RANGE[1],
              })}
            >
              <Input inputMode="numeric" value={ow} onChange={(e) => setOw(e.target.value)} />
            </Field>
          </div>
          <h2 className="cmp-h2">{t("complaints.settings.redo")}</h2>
          <p className="cmp-muted">
            {isOwner ? t("complaints.settings.redoHint") : t("complaints.settings.redoOwnerOnly")}
          </p>
          <Toggle
            checked={incentive}
            disabled={!isOwner}
            label={t("complaints.settings.redoIncentive")}
            hint={t("complaints.settings.redoIncentiveHint")}
            stateWords={[t("complaints.list.yes"), t("complaints.list.no")]}
            onChange={setIncentive}
          />
          <Toggle
            checked={invoice}
            disabled={!isOwner}
            label={t("complaints.settings.redoInvoice")}
            hint={t("complaints.settings.redoInvoiceHint")}
            stateWords={[t("complaints.list.yes"), t("complaints.list.no")]}
            onChange={setInvoice}
          />
          <Toggle
            checked={driver}
            disabled={!isOwner}
            label={t("complaints.settings.redoDriver")}
            hint={t("complaints.settings.redoDriverHint")}
            stateWords={[t("complaints.list.yes"), t("complaints.list.no")]}
            onChange={setDriver}
          />
          <ComplaintsErrors errors={errors} />
          {saved ? (
            <p className="cmp-muted" role="status">
              {t("complaints.common.saved")}
            </p>
          ) : null}
          <div className="cmp-actions cmp-actions--start">
            <ActionButton busy={busy} doneLabel={false} variant="primary" type="submit">
              {t("complaints.common.save")}
            </ActionButton>
          </div>
        </form>
      </Card>
      <Card title={t("complaints.settings.categories")}>
        <p className="cmp-muted">{t("complaints.settings.categoriesHint")}</p>
        <ul className="cmp-rows">
          {categories.map((c) => (
            <CategoryItem
              key={`${c.id}-${c.label}-${c.is_active}`}
              row={c}
              save={actions.saveCategory}
            />
          ))}
          <CategoryItem row={null} save={actions.saveCategory} />
        </ul>
      </Card>
    </div>
  );
}
