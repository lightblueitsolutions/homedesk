"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useMemo, useState, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Button, Dialog, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import type { AdminErrorKey, AdminResult } from "../../admin-model";
import type { RoleInput } from "../../server/admin-actions";
import { cleanGrants, summary, type Grants } from "../../role-grid";
import { Errors } from "./Errors";
import { Field } from "./Field";
import { RoleGrid } from "./RoleGrid";
import "./admin.css";
import "./role-grid.css";

export interface RoleEditorRole {
  /** Empty for a new role (also a duplicate, which is saved only on Proceed). */
  id: string | null;
  name: string;
  description: string;
  isDriver: boolean;
  isActive: boolean;
  staffCount: number;
  /** The role a duplicate came from. */
  copiedFromRoleId: string | null;
  /** When its access was last saved (drives the "New" badges); null for a new role. */
  savedAt: string | null;
}

/**
 * The one Role Master screen (standard 6.3) to create, edit, duplicate and view a role. Two steps
 * with a step indicator: 1. Details (name, description, driver, in use, and any section a later
 * standard adds, such as two-factor), 2. Access (the shared grid). Proceed and Cancel sit in a
 * footer pinned to the bottom; Cancel with changes asks "Discard changes?" in the app.
 */
export function RoleEditor({
  mode,
  role,
  grants,
  save,
  detailsExtra,
}: {
  mode: "new" | "edit" | "view";
  role: RoleEditorRole;
  grants: Record<string, string>;
  save?: WithKey<(input: RoleInput) => Promise<AdminResult<{ role_id: string }>>>;
  /** More of step 1 (standard 5.7 two-factor goes here). */
  detailsExtra?: ReactNode;
}) {
  const router = useRouter();
  const readOnly = mode === "view" || !save;
  const start = useMemo(() => cleanGrants(grants), [grants]);
  const [step, setStep] = useState<1 | 2>(1);
  const [name, setName] = useState(role.name);
  const [description, setDescription] = useState(role.description);
  const [isDriver, setIsDriver] = useState(role.isDriver);
  const [isActive, setIsActive] = useState(role.isActive);
  const [perms, setPerms] = useState<Grants>(start);
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [confirm, setConfirm] = useState<null | "discard" | "empty">(null);

  const dirty =
    name !== role.name ||
    description !== role.description ||
    isDriver !== role.isDriver ||
    isActive !== role.isActive ||
    JSON.stringify(perms) !== JSON.stringify(start) ||
    (mode === "new" && role.copiedFromRoleId !== null);
  const nameOk = name.trim().length >= 2 && name.trim().length <= 60;
  const count = summary(perms);

  const leave = () => router.push("/staff/roles");
  const doSave = async () => {
    if (!save) return;
    setBusy(true);
    setErrors([]);
    const r = await keyedAnswer(
      save,
      "RoleEditor.save",
    )({
      roleId: role.id,
      name: name.trim(),
      description: description.trim(),
      isDriver,
      isActive,
      copiedFromRoleId: role.copiedFromRoleId,
      permissions: perms,
    });
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      if (r.errors.some((e) => e === "name_invalid" || e === "name_taken")) setStep(1);
      return;
    }
    router.push(`/staff/roles/${r.data.role_id}?saved=1`);
    router.refresh();
  };
  const proceed = () => {
    if (step === 1) {
      if (!nameOk) {
        setErrors(["name_invalid"]);
        return;
      }
      setErrors([]);
      setStep(2);
      return;
    }
    if (count.on === 0) setConfirm("empty");
    else void doSave();
  };

  return (
    <div className="rg-editor">
      <ol className="rg-steps" aria-label={t("access.roleGrid.steps.label")}>
        {([1, 2] as const).map((n) => (
          <li key={n}>
            <button
              type="button"
              className="rg-steps__item hd-focusable"
              aria-current={step === n ? "step" : undefined}
              disabled={n === 2 && !nameOk}
              onClick={() => setStep(n)}
            >
              <span className="rg-steps__num" aria-hidden="true">
                {n}
              </span>
              {t(n === 1 ? "access.roleGrid.steps.details" : "access.roleGrid.steps.access")}
            </button>
          </li>
        ))}
      </ol>

      {readOnly ? <p className="adm-note">{t("access.roleGrid.viewOnly")}</p> : null}

      {step === 1 ? (
        <section className="adm-panel" aria-label={t("access.roleGrid.steps.details")}>
          <div className="adm-grid">
            <Field label={t("access.admin.roles.name")} required>
              <Input
                value={name}
                maxLength={60}
                disabled={readOnly}
                onChange={(e) => setName(e.target.value)}
              />
            </Field>
            <Field
              label={t("access.roleGrid.description")}
              hint={t("access.roleGrid.descriptionHint")}
            >
              <Input
                value={description}
                maxLength={300}
                disabled={readOnly}
                onChange={(e) => setDescription(e.target.value)}
              />
            </Field>
          </div>
          <Toggle
            checked={isDriver}
            disabled={readOnly}
            onChange={setIsDriver}
            label={t("access.admin.roles.isDriver")}
            hint={t("access.admin.roles.isDriverHint")}
          />
          <Toggle
            checked={isActive}
            disabled={readOnly}
            onChange={setIsActive}
            label={t("access.admin.roles.isActive")}
            hint={
              role.staffCount > 0
                ? t("access.admin.roles.inUse", { count: role.staffCount })
                : t("access.admin.roles.isActiveHint")
            }
          />
          {detailsExtra}
        </section>
      ) : (
        <RoleGrid
          grants={perms}
          onChange={setPerms}
          readOnly={readOnly}
          savedAt={mode === "new" ? null : role.savedAt}
        />
      )}

      <Errors errors={errors} />

      <div className="rg-footer" role="group" aria-label={t("access.roleGrid.footer")}>
        <span className="rg-footer__summary" aria-live="polite">
          {t("access.roleGrid.summary", { on: count.on, total: count.total })}
        </span>
        <div className="adm-buttons">
          <Button
            variant="secondary"
            onClick={() => (dirty && !readOnly ? setConfirm("discard") : leave())}
          >
            {readOnly ? t("access.roleGrid.close") : t("access.admin.cancel")}
          </Button>
          {step === 2 ? (
            <Button variant="secondary" onClick={() => setStep(1)}>
              {t("access.roleGrid.back")}
            </Button>
          ) : null}
          {readOnly && step === 2 ? null : (
            <ActionButton
              variant="primary"
              busy={busy}
              doneLabel={false}
              onAction={() => (readOnly ? setStep(2) : proceed())}
            >
              {step === 2 ? t("access.roleGrid.saveRole") : t("access.roleGrid.proceed")}
            </ActionButton>
          )}
        </div>
      </div>

      <Dialog
        open={confirm === "discard"}
        title={t("access.roleGrid.discardTitle")}
        description={t("access.roleGrid.discardBody")}
        onClose={() => setConfirm(null)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setConfirm(null)}>
              {t("access.roleGrid.keepEditing")}
            </Button>
            <Button variant="danger" onClick={leave}>
              {t("access.roleGrid.discard")}
            </Button>
          </>
        }
      />
      <Dialog
        open={confirm === "empty"}
        title={t("access.roleGrid.emptyTitle")}
        description={t("access.roleGrid.emptyBody")}
        onClose={() => setConfirm(null)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setConfirm(null)}>
              {t("access.roleGrid.keepEditing")}
            </Button>
            <ActionButton
              variant="primary"
              busy={busy}
              doneLabel={false}
              onAction={() => {
                setConfirm(null);
                void doSave();
              }}
            >
              {t("access.roleGrid.saveAnyway")}
            </ActionButton>
          </>
        }
      />
    </div>
  );
}
