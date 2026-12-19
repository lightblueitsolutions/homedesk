"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  PROMISE_RANGE,
  settingsProblems,
  type CompensationKind,
  type OffersResult,
  type OffersSettings,
  type SettingsPatch,
  type WorkspaceOffers,
} from "../model";
import { OffersErrors, Segmented, useOffersAction } from "./shared";

type Save = (patch: SettingsPatch) => Promise<OffersResult>;

function WorkspaceCard({
  ws,
  settings,
  save,
}: {
  ws: WorkspaceOffers;
  settings: OffersSettings;
  save: WithKey<Save>;
}) {
  const router = useRouter();
  const [form, setForm] = useState<SettingsPatch>({
    workspaceId: ws.workspace_id,
    promisedMinutes: String(ws.promised_minutes),
    compensationKind: ws.compensation_kind,
    compensationPoints: ws.compensation_points === null ? "" : String(ws.compensation_points),
    compensationVoucherId: ws.compensation_voucher_id ?? "",
    needsApproval: ws.needs_approval,
    urgentSurchargeAmount: String(ws.urgent_surcharge_amount),
  });
  const [saved, setSaved] = useState(false);
  const { busy, errors, setErrors, run } = useOffersAction();
  const ro = !settings.can_edit;
  const titleId = `dof-ws-${ws.workspace_id}`;
  const set = <K extends keyof SettingsPatch>(k: K, v: SettingsPatch[K]) => {
    setSaved(false);
    setForm((f) => ({ ...f, [k]: v }));
  };

  const submit = async () => {
    const problems = settingsProblems(form);
    if (problems.length) {
      setErrors(problems);
      return;
    }
    if (await run(() => keyed(save)(form))) {
      setSaved(true);
      router.refresh();
    }
  };

  return (
    <form
      className="dof-card"
      aria-labelledby={titleId}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <h2 className="dof-card__title" id={titleId}>
        {ws.name}
      </h2>
      <div className="dof-grid">
        <Field
          label={t("deliveryOffers.settings.surcharge")}
          hint={t("deliveryOffers.settings.surchargeHint")}
        >
          <Input
            inputMode="decimal"
            value={form.urgentSurchargeAmount}
            disabled={ro}
            onChange={(e) => set("urgentSurchargeAmount", e.target.value)}
          />
        </Field>
        <Field
          label={t("deliveryOffers.settings.promised")}
          hint={t("deliveryOffers.settings.promisedHint", {
            min: PROMISE_RANGE[0],
            max: PROMISE_RANGE[1].toLocaleString("en-IN"),
          })}
        >
          <Input
            inputMode="numeric"
            value={form.promisedMinutes}
            disabled={ro}
            onChange={(e) => set("promisedMinutes", e.target.value)}
          />
        </Field>
      </div>
      <Segmented<CompensationKind>
        label={t("deliveryOffers.settings.compensation")}
        value={form.compensationKind}
        disabled={ro}
        onChange={(v) => set("compensationKind", v)}
        options={(["none", "points", "voucher"] as const).map((k) => ({
          value: k,
          label: t(`deliveryOffers.settings.kinds.${k}`),
        }))}
      />
      {form.compensationKind === "points" ? (
        <>
          <Field
            label={t("deliveryOffers.settings.points")}
            hint={t("deliveryOffers.settings.pointsHint")}
          >
            <Input
              inputMode="decimal"
              value={form.compensationPoints}
              disabled={ro}
              onChange={(e) => set("compensationPoints", e.target.value)}
            />
          </Field>
          {!settings.is_loyalty_on ? (
            <p className="dof-muted">{t("deliveryOffers.settings.loyaltyOff")}</p>
          ) : null}
        </>
      ) : null}
      {form.compensationKind === "voucher" ? (
        settings.vouchers.length ? (
          <Field label={t("deliveryOffers.settings.voucher")}>
            <Select
              value={form.compensationVoucherId}
              disabled={ro}
              onChange={(e) => set("compensationVoucherId", e.target.value)}
              options={[
                { value: "", label: t("deliveryOffers.settings.voucherPick") },
                ...settings.vouchers.map((v) => ({ value: v.id, label: v.name })),
              ]}
            />
          </Field>
        ) : (
          <p className="dof-muted">{t("deliveryOffers.settings.noVouchers")}</p>
        )
      ) : null}
      {form.compensationKind !== "none" ? (
        <Toggle
          checked={form.needsApproval}
          disabled={ro}
          label={t("deliveryOffers.settings.needsApproval")}
          hint={t("deliveryOffers.settings.needsApprovalHint")}
          onChange={(on) => set("needsApproval", on)}
        />
      ) : null}
      <OffersErrors errors={errors} />
      {saved ? (
        <p className="dof-muted" role="status">
          {t("deliveryOffers.settings.saved")}
        </p>
      ) : null}
      {ro ? null : (
        <div className="dof-buttons">
          <ActionButton busy={busy} doneLabel={false} variant="primary" type="submit">
            {t("deliveryOffers.settings.save")}
          </ActionButton>
        </div>
      )}
    </form>
  );
}

/**
 * Urgent and late delivery (Phase 3 sections 8.2 and 8.3): per workspace, the urgent surcharge,
 * the promised time after Dispatched, and the compensation for a late order.
 */
export function OffersSettingsScreen({
  settings,
  save,
}: {
  settings: OffersSettings | null;
  save: WithKey<Save>;
}) {
  return (
    <div className="dof-screen">
      <header className="dof-head">
        <h1 className="dof-title">{t("deliveryOffers.settings.title")}</h1>
        <p className="dof-muted">{t("deliveryOffers.settings.hint")}</p>
        {settings && !settings.can_edit ? (
          <p className="dof-muted">{t("deliveryOffers.settings.readOnly")}</p>
        ) : null}
      </header>
      {!settings || settings.workspaces.length === 0 ? (
        <p className="dof-muted">{t("deliveryOffers.settings.none")}</p>
      ) : (
        settings.workspaces.map((w) => (
          <WorkspaceCard key={w.workspace_id} ws={w} settings={settings} save={save} />
        ))
      )}
    </div>
  );
}
