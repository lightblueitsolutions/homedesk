"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useState } from "react";
import {
  ActionButton,
  Badge,
  Card,
  Input,
  PageHeader,
  SavedSignal,
  Toggle,
  isSavedNote,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  ROLE_KEYS,
  type AccessRole,
  type ActionResult,
  type DashboardAccess,
  type InsightsErrorKey,
  type RoleKey,
} from "../model";

const KEY_FIELD: Record<RoleKey, "view_dashboard" | "compare_branches" | "all_branches"> = {
  "insights.view_dashboard": "view_dashboard",
  "insights.compare_branches": "compare_branches",
  "access.all_branches": "all_branches",
};

/**
 * Dashboard access, the Owner's screen (DL-355): who may see the dashboard. Built-in roles are
 * shown with what they get and cannot be changed; each custom role has three toggles. A view-only
 * dashboard role can be created here and given to a person on the Staff screen.
 */
export function DashboardAccessScreen({
  initial,
  actions,
}: {
  initial: DashboardAccess;
  actions: {
    setRoleKey: WithKey<
      (input: { roleId: string; key: RoleKey; on: boolean }) => Promise<ActionResult<unknown>>
    >;
    createViewerRole: WithKey<
      (input: {
        name: string;
        compare: boolean;
        allBranches: boolean;
      }) => Promise<ActionResult<unknown>>
    >;
    reload: () => Promise<DashboardAccess | null>;
  };
}) {
  const [access, setAccess] = useState(initial);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<InsightsErrorKey | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [name, setName] = useState("");
  const [compare, setCompare] = useState(false);
  const [allBranches, setAllBranches] = useState(true);

  const reload = async () => {
    const next = await actions.reload().catch(() => null);
    if (next) setAccess(next);
  };

  const switchKey = async (role: AccessRole, key: RoleKey, on: boolean) => {
    setBusy(`${role.id}:${key}`);
    setError(null);
    setNotice(null);
    const r = await keyed(
      actions.setRoleKey,
      "DashboardAccessScreen.setRoleKey",
    )({ roleId: role.id, key, on }).catch(() => null);
    setBusy(null);
    if (!r || !r.ok) {
      setError(r && !r.ok ? (r.errors[0] ?? "failed") : "failed");
      return;
    }
    setNotice(t("insights.access.saved"));
    await reload();
  };

  const create = async () => {
    setBusy("create");
    setError(null);
    setNotice(null);
    const r = await keyed(
      actions.createViewerRole,
      "DashboardAccessScreen.createViewerRole",
    )({ name, compare, allBranches }).catch(() => null);
    setBusy(null);
    if (!r || !r.ok) {
      setError(r && !r.ok ? (r.errors[0] ?? "failed") : "failed");
      return;
    }
    setName("");
    setNotice(t("insights.access.create.created"));
    await reload();
  };

  const builtIn = access.roles.filter((r) => r.is_built_in);
  const custom = access.roles.filter((r) => !r.is_built_in);

  return (
    <div className="app-stack insights">
      <PageHeader
        title={t("insights.access.title")}
        breadcrumbs={[t("insights.access.breadcrumb")]}
      />
      <p className="insights-muted">{t("insights.access.intro")}</p>

      {error ? (
        <p className="insights-error" role="alert">
          {t(`insights.access.errors.${error}`)}
        </p>
      ) : null}
      <SavedSignal
        show={isSavedNote(notice ? { ok: true, text: notice } : null)}
        message={notice ?? undefined}
      />
      {notice && !isSavedNote({ ok: true, text: notice }) ? (
        <p className="insights-notice" role="status">
          {notice}
        </p>
      ) : null}

      <Card title={t("insights.access.customRoles")}>
        {custom.length === 0 ? (
          <p className="insights-muted">{t("insights.access.noCustom")}</p>
        ) : (
          <ul className="insights-roles">
            {custom.map((role) => (
              <li key={role.id} className="insights-role">
                <div className="insights-role__head">
                  <span className="insights-role__name">{role.name}</span>
                  {role.is_view_only ? (
                    <Badge tone="info">{t("insights.access.viewOnly")}</Badge>
                  ) : null}
                  <span className="insights-muted">
                    {t("insights.access.staffCount", { count: role.staff_count })}
                  </span>
                </div>
                <div className="insights-role__toggles">
                  {ROLE_KEYS.filter(
                    (k) => k === "insights.view_dashboard" || role.view_dashboard,
                  ).map((key) => {
                    const field = KEY_FIELD[key];
                    return (
                      <Toggle
                        key={key}
                        id={`role-${role.id}-${field}`}
                        checked={role[field]}
                        disabled={busy !== null}
                        label={t(`insights.access.keys.${field}`)}
                        hint={t(`insights.access.keys.${field}Hint`)}
                        onChange={(on) => void switchKey(role, key, on)}
                      />
                    );
                  })}
                </div>
              </li>
            ))}
          </ul>
        )}
      </Card>

      <Card title={t("insights.access.create.title")} subtitle={t("insights.access.create.hint")}>
        <div className="insights-create">
          <Field label={t("insights.access.create.name")}>
            <Input
              value={name}
              maxLength={60}
              placeholder={t("insights.access.create.namePlaceholder")}
              onChange={(e) => setName(e.target.value)}
            />
          </Field>
          <Toggle
            checked={allBranches}
            onChange={setAllBranches}
            label={t("insights.access.create.allBranches")}
            hint={t("insights.access.keys.all_branchesHint")}
          />
          <Toggle
            checked={compare}
            onChange={setCompare}
            label={t("insights.access.create.compare")}
            hint={t("insights.access.keys.compare_branchesHint")}
          />
          <div className="insights-create__actions">
            <ActionButton
              doneLabel={false}
              variant="primary"
              disabled={busy !== null || name.trim().length < 2}
              onAction={() => create()}
            >
              {t("insights.access.create.submit")}
            </ActionButton>
            <Link className="insights-link" href="/staff" prefetch={false}>
              {t("insights.access.staffLink")}
            </Link>
          </div>
        </div>
      </Card>

      <Card title={t("insights.access.builtInRoles")}>
        <p className="insights-muted">{t("insights.access.ownerLine")}</p>
        <p className="insights-muted">{t("insights.access.managerLine")}</p>
        <ul className="insights-roles">
          {builtIn.map((role) => (
            <li key={role.id} className="insights-role">
              <div className="insights-role__head">
                <span className="insights-role__name">{role.name}</span>
                <Badge tone="neutral" dot={false}>
                  {t("insights.access.builtInFixed")}
                </Badge>
                <span className="insights-muted">
                  {t("insights.access.staffCount", { count: role.staff_count })}
                </span>
              </div>
            </li>
          ))}
        </ul>
      </Card>
    </div>
  );
}
