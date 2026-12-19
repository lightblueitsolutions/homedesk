"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Button, Dialog, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  permissionScopes,
  type AdminErrorKey,
  type AdminResult,
  type Scope,
} from "../../admin-model";
import type { RoleInput } from "../../server/admin-actions";
import { Errors } from "./Errors";
import { Field } from "./Field";
import "./admin.css";

/**
 * A permission's label: from access.json, or from the owning module's own language file
 * (`<module>.permissions.<rest of key>`), so a module adding permissions keeps its labels with it.
 */
export function permissionLabel(key: string): string {
  const own = `access.permissions.${key}`;
  const fromAccess = t(own);
  if (fromAccess !== own) return fromAccess;
  const [module = "", ...rest] = key.split(".");
  // A module key with an underscore (ai_assistant) keeps its words in its camelCase file.
  const file = module.replace(/_([a-z])/g, (_m, c: string) => c.toUpperCase());
  const theirs = `${file}.permissions.${rest.join(".")}`;
  const fromModule = t(theirs);
  return fromModule !== theirs ? fromModule : key;
}

/** "Copy" on a role: asks for the new role's name, then opens the new role's editor. */
export function CopyRoleButton({
  sourceRoleId,
  sourceName,
  copy,
}: {
  sourceRoleId: string;
  sourceName: string;
  copy: WithKey<
    (input: { sourceRoleId: string; name: string }) => Promise<AdminResult<{ role_id: string }>>
  >;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [name, setName] = useState("");
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  return (
    <>
      <Button
        size="sm"
        variant="secondary"
        onClick={() => {
          setName(t("access.admin.roles.copyName", { name: sourceName }));
          setErrors([]);
          setOpen(true);
        }}
      >
        {t("access.admin.roles.copy")}
      </Button>
      <Dialog
        open={open}
        title={t("access.admin.roles.copyTitle", { name: sourceName })}
        description={t("access.admin.roles.copyHint")}
        onClose={() => setOpen(false)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setOpen(false)}>
              {t("access.admin.cancel")}
            </Button>
            <ActionButton
              doneLabel={false}
              variant="primary"
              disabled={busy}
              onAction={async () => {
                setBusy(true);
                const r = await keyed(copy)({ sourceRoleId, name });
                setBusy(false);
                if (r.ok) router.push(`/staff/roles/${r.data.role_id}`);
                else setErrors(r.errors);
              }}
            >
              {t("access.admin.roles.copySubmit")}
            </ActionButton>
          </>
        }
      >
        <Field label={t("access.admin.roles.name")}>
          <Input value={name} maxLength={60} onChange={(e) => setName(e.target.value)} />
        </Field>
        <Errors errors={errors} />
      </Dialog>
    </>
  );
}

/**
 * Role editor (Phase 1 section 4.1, 4.6): name, "Role is a driver", and one toggle per permission,
 * with "Own jobs" / "Verification stage only" where the permission allows it. Built-in roles are
 * shown read-only: the Owner copies one to change it.
 */
export function RoleEditor({
  role,
  groups,
  grants,
  readOnly,
  save,
}: {
  role: { id: string; name: string; isDriver: boolean; isActive: boolean; staffCount: number };
  groups: Array<{ module: string; keys: string[] }>;
  grants: Record<string, string>;
  readOnly: boolean;
  save: WithKey<(input: RoleInput) => Promise<AdminResult<{ role_id: string }>>>;
}) {
  const router = useRouter();
  const [name, setName] = useState(role.name);
  const [isDriver, setIsDriver] = useState(role.isDriver);
  const [isActive, setIsActive] = useState(role.isActive);
  const [perms, setPerms] = useState<Record<string, string>>(grants);
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);

  const set = (key: string, scope: string | null) =>
    setPerms((cur) => {
      const next = { ...cur };
      if (scope) next[key] = scope;
      else delete next[key];
      return next;
    });

  return (
    <form
      className="app-stack"
      onSubmit={async (e) => {
        e.preventDefault();
        setBusy(true);
        setErrors([]);
        setSaved(false);
        const r = await keyed(save)({
          roleId: role.id,
          name,
          isDriver,
          isActive,
          permissions: perms,
        });
        setBusy(false);
        if (r.ok) {
          setSaved(true);
          router.refresh();
        } else setErrors(r.errors);
      }}
    >
      <section className="adm-panel">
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
      </section>

      {groups.map((g) => (
        <section key={g.module} className="adm-panel" aria-labelledby={`perm-${g.module}`}>
          <h2 id={`perm-${g.module}`} className="adm-panel__title">
            {t(`access.admin.modules.${g.module}`)}
          </h2>
          <div>
            {g.keys.map((key) => {
              const scopes = permissionScopes(key);
              const current = perms[key] ?? null;
              const label = permissionLabel(key);
              return (
                <div key={key} className="adm-perm">
                  <Toggle
                    id={`perm-${key}`}
                    checked={current !== null}
                    disabled={readOnly}
                    label={label}
                    onChange={(on) => set(key, on ? (current ?? "full") : null)}
                  />
                  {scopes.length > 1 && current !== null ? (
                    <div
                      className="adm-seg"
                      role="group"
                      aria-label={t("access.admin.roles.scopeFor", { name: label })}
                    >
                      {scopes.map((s: Scope) => (
                        <button
                          key={s}
                          type="button"
                          aria-pressed={current === s}
                          disabled={readOnly}
                          onClick={() => set(key, s)}
                        >
                          {t(`access.admin.scopes.${s}`)}
                        </button>
                      ))}
                    </div>
                  ) : null}
                </div>
              );
            })}
          </div>
        </section>
      ))}

      <Errors errors={errors} />
      {saved ? (
        <p className="adm-note" role="status">
          {t("access.admin.saved")}
        </p>
      ) : null}
      {readOnly ? null : (
        <div className="adm-buttons">
          <ActionButton busy={busy} doneLabel={false} variant="primary" type="submit">
            {t("access.admin.save")}
          </ActionButton>
        </div>
      )}
    </form>
  );
}
