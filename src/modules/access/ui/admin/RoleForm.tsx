"use client";

import { useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { Button, Dialog, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import type { AdminErrorKey, AdminResult } from "../../admin-model";
import type { RoleInput } from "../../server/admin-actions";
import { cleanRights, summary } from "../../role-grid";
import { Errors } from "./Errors";
import { Field } from "./Field";
import { RoleGrid } from "./RoleGrid";
import "./admin.css";
import "./role-grid.css";

export interface RoleFormRole {
  id: string | null;
  name: string;
  description: string | null;
  isDriver: boolean;
  isActive: boolean;
  staffCount: number;
}

/**
 * One screen for creating, editing and viewing a role (standard 6.3). New role has two steps,
 * Details then Access, with the step shown at the top; edit shows both on one page. Proceed / Save
 * and Cancel sit in a footer pinned to the bottom with the live summary. Cancel with changes asks
 * "Discard changes?"; saving a role with nothing on asks first.
 */
export function RoleForm({
  mode,
  role,
  grants,
  keyAddedAt,
  savedAt,
  save,
}: {
  mode: "new" | "edit" | "view";
  role: RoleFormRole;
  grants: Record<string, string>;
  keyAddedAt: Record<string, string>;
  savedAt: string | null;
  save: WithKey<(input: RoleInput) => Promise<AdminResult<{ role_id: string }>>>;
}) {
  const router = useRouter();
  const readOnly = mode === "view";
  const [step, setStep] = useState<1 | 2>(mode === "new" ? 1 : 2);
  const [name, setName] = useState(role.name);
  const [description, setDescription] = useState(role.description ?? "");
  const [isDriver, setIsDriver] = useState(role.isDriver);
  const [isActive, setIsActive] = useState(role.isActive);
  const [rights, setRights] = useState<Record<string, string>>(grants);
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const [asking, setAsking] = useState<"discard" | "empty" | null>(null);

  const dirty = useMemo(
    () =>
      name !== role.name ||
      description !== (role.description ?? "") ||
      isDriver !== role.isDriver ||
      isActive !== role.isActive ||
      JSON.stringify(Object.entries(rights).sort()) !==
        JSON.stringify(Object.entries(grants).sort()),
    [name, description, isDriver, isActive, rights, role, grants],
  );
  const count = summary(rights);
  const nameOk = name.trim().length >= 2 && name.trim().length <= 60;

  const leave = () => router.push("/staff/roles");

  async function doSave() {
    setAsking(null);
    setBusy(true);
    setErrors([]);
    setSaved(false);
    const r = await keyed(save)({
      roleId: role.id,
      name: name.trim(),
      description: description.trim() || null,
      isDriver,
      isActive,
      permissions: cleanRights(rights),
    });
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      if (mode === "new" && r.errors.some((e) => e === "name_invalid" || e === "name_taken"))
        setStep(1);
      return;
    }
    if (mode === "new") router.push(`/staff/roles/${r.data.role_id}`);
    else {
      setSaved(true);
      router.refresh();
    }
  }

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
    if (count.on === 0) setAsking("empty");
    else void doSave();
  };

  const cancel = () => (dirty ? setAsking("discard") : leave());

  return (
    <form
      className="app-stack"
      onSubmit={(e) => {
        e.preventDefault();
        if (!readOnly) proceed();
      }}
    >
      {mode === "new" ? (
        <ol className="rg-steps" aria-label={t("roles.steps.label")}>
          {([1, 2] as const).map((n) => (
            <li key={n} aria-current={step === n ? "step" : undefined}>
              <span className="rg-steps__n" aria-hidden="true">
                {n}
              </span>
              {t(n === 1 ? "roles.steps.details" : "roles.steps.access")}
            </li>
          ))}
        </ol>
      ) : null}

      {step === 1 || mode !== "new" ? (
        <section className="adm-panel" aria-label={t("roles.steps.details")}>
          {readOnly ? <p className="adm-note">{t("access.admin.roles.builtInNote")}</p> : null}
          <div className="adm-grid">
            <Field label={t("access.admin.roles.name")} required>
              <Input
                value={name}
                maxLength={60}
                disabled={readOnly}
                onChange={(e) => setName(e.target.value)}
              />
            </Field>
            <Field label={t("roles.details.description")} hint={t("roles.details.descriptionHint")}>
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
          {mode === "new" ? null : (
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
          )}
        </section>
      ) : null}

      {step === 2 ? (
        <section aria-label={t("roles.grid.title")} className="app-stack">
          <h2 className="adm-panel__title">{t("roles.grid.title")}</h2>
          <RoleGrid
            rights={rights}
            onChange={(next) => {
              setSaved(false);
              setRights(next);
            }}
            readOnly={readOnly}
            keyAddedAt={keyAddedAt}
            savedAt={mode === "edit" ? savedAt : null}
          />
        </section>
      ) : null}

      <Errors errors={errors} />
      {saved ? (
        <p className="adm-note" role="status">
          {t("access.admin.saved")}
        </p>
      ) : null}

      <div className="rg-footer">
        <div className="rg-footer__summary" aria-live="polite">
          <strong>{t("roles.summary", { on: count.on, total: count.total })}</strong>
          <span className="rg-muted">{t("roles.summaryHint")}</span>
        </div>
        {readOnly ? null : (
          <div className="rg-footer__buttons">
            {mode === "new" && step === 2 ? (
              <Button variant="secondary" type="button" onClick={() => setStep(1)}>
                {t("roles.footer.back")}
              </Button>
            ) : null}
            <Button variant="secondary" type="button" onClick={cancel}>
              {t("roles.footer.cancel")}
            </Button>
            <Button variant="primary" type="submit" disabled={busy}>
              {mode === "new" ? t("roles.footer.proceed") : t("roles.footer.save")}
            </Button>
          </div>
        )}
      </div>

      <Dialog
        open={asking === "discard"}
        title={t("roles.discard.title")}
        description={t("roles.discard.body")}
        onClose={() => setAsking(null)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setAsking(null)}>
              {t("roles.discard.keep")}
            </Button>
            <Button variant="primary" onClick={leave}>
              {t("roles.discard.confirm")}
            </Button>
          </>
        }
      />
      <Dialog
        open={asking === "empty"}
        title={t("roles.empty.title")}
        description={t("roles.empty.body")}
        onClose={() => setAsking(null)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setAsking(null)}>
              {t("roles.discard.keep")}
            </Button>
            <Button variant="primary" onClick={() => void doSave()}>
              {t("roles.empty.confirm")}
            </Button>
          </>
        }
      />
    </form>
  );
}
